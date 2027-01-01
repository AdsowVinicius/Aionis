# frozen_string_literal: true

require "digest"

module Aionis
  module OpenFinance
    # Importa um extrato OFX: acha ou cria a conta, grava as movimentações sem
    # duplicar e roda a conciliação. Não cria lançamentos. O arquivo não é guardado.
    # Não consome cota do plano: não há custo de leitura nem de IA.
    class OfxImport
      # Acima disso a conciliação vai para segundo plano.
      INLINE_RECONCILE = 300

      # Bancos mais comuns, só para dar nome à conta.
      BANKS = {
        "001" => "Banco do Brasil", "033" => "Santander", "041" => "Banrisul", "077" => "Inter",
        "104" => "Caixa", "208" => "BTG Pactual", "212" => "Banco Original", "237" => "Bradesco",
        "260" => "Nubank", "290" => "PagBank", "323" => "Mercado Pago", "336" => "C6 Bank",
        "341" => "Itaú", "380" => "PicPay", "422" => "Safra", "748" => "Sicredi", "756" => "Sicoob"
      }.freeze

      Result = Struct.new(:accounts, :created, :duplicates, :queued, :error, keyword_init: true) do
        def success? = error.nil?
      end

      def self.call(workspace:, data:) = new(workspace, data).call

      def initialize(workspace, data)
        @workspace = workspace
        @data      = data
      end

      def call
        statements = Ofx::Parser.call(@data)
        created = []
        duplicates = 0
        accounts = []

        # Uma importação por vez em cada espaço (clique repetido não duplica).
        @workspace.with_lock do
          statements.each do |statement|
            rows = rows_for(statement)
            account = resolve_account(statement, rows)
            outcome = StatementImporter.call(account, rows, source: :ofx)
            update_balance(account, statement, rows)
            accounts << account
            created.concat(outcome.created)
            duplicates += outcome.duplicates
          end
        end

        audit(accounts.size, created.size, duplicates)
        queued = reconcile(created)
        Result.new(accounts: accounts.uniq.size, created: created.size, duplicates: duplicates, queued: queued)
      rescue Ofx::Parser::Error => e
        Result.new(accounts: 0, created: 0, duplicates: 0, queued: false, error: e.message)
      end

      private

      # Chave de cada movimentação: FITID (junto com data e valor, porque há banco
      # que repete o FITID); sem FITID, uma impressão de data, valor e histórico.
      # Linhas idênticas no mesmo arquivo são movimentações distintas (#2, #3...).
      def rows_for(statement)
        seen = Hash.new(0)
        statement.transactions.map do |t|
          description = [ t.name, t.memo ].compact_blank.uniq.join(" - ").truncate(255)
          stamp = "#{t.posted_on.strftime('%Y%m%d')}:#{t.amount_cents}"
          base = if t.fitid.present?
            "fitid:#{t.fitid.first(120)}:#{stamp}"
          else
            "fp:#{stamp}:#{Digest::SHA256.hexdigest(description.downcase).first(16)}"
          end
          occurrence = (seen[base] += 1)

          StatementImporter::Row.new(
            key: occurrence > 1 ? "#{base}##{occurrence}" : base,
            amount_cents: t.amount_cents.abs,
            direction: t.amount_cents.negative? ? "debit" : "credit",
            posted_on: t.posted_on,
            description: description,
            raw: { "fitid" => t.fitid }.compact
          )
        end
      end

      def resolve_account(statement, rows)
        bank_code = AccountIdentity.normalize_bank_code(statement.bank_code)
        number = statement.account_id.downcase.gsub(/[^a-z0-9]/, "")
        ref = [ bank_code, statement.kind, statement.branch.to_s.gsub(/\D/, ""), number ].join(":")
        identity = AccountIdentity.new(bank_code: bank_code, branch: statement.branch,
                                       number: statement.account_id, kind: statement.kind)
        matcher = AccountMatcher.new(@workspace)

        account = @workspace.bank_accounts.find_by(ofx_ref: ref) ||
                  matcher.by_identity(identity).first ||
                  matcher.by_overlap(identity, rows, @workspace.bank_accounts.where(ofx_ref: nil).to_a)

        if account
          account.update!(ofx_ref: account.ofx_ref || ref, bank_code: account.bank_code || bank_code)
          return account
        end

        institution = BANKS[bank_code] || statement.bank_name.presence&.truncate(60) || "Banco"
        label = statement.kind == "credit" ? "Cartão" : "Conta"
        @workspace.bank_accounts.create!(
          source: "ofx", external_id: "ofx:#{ref}", ofx_ref: ref,
          name: "#{label} •••• #{number.last(4)}", institution: institution, bank_code: bank_code,
          branch: statement.branch, number: statement.account_id, kind: statement.kind, currency: "BRL"
        )
      end

      # O saldo de contas conectadas vem da API.
      def update_balance(account, statement, rows)
        return if account.consent_id

        latest = account.bank_transactions.maximum(:posted_on)
        newest = rows.map(&:posted_on).max
        attrs = { last_synced_at: Time.current }
        if statement.balance_cents && (latest.nil? || (newest && newest >= latest))
          attrs[:balance_cents] = statement.balance_cents
        end
        account.update!(attrs)
      end

      def reconcile(created)
        ids = created.sort_by { |t| [ t.posted_on, t.id ] }.map(&:id)
        return false if ids.empty?

        if ids.size > INLINE_RECONCILE
          ReconcileJob.perform_later(@workspace.id, ids)
          true
        else
          ReconcileJob.perform_now(@workspace.id, ids)
          false
        end
      end

      def audit(accounts, created, duplicates)
        AuditLog.log(
          action: "integration", origin: "user", workspace: @workspace, user: Current.user,
          provider: "ofx", reason: "Extrato OFX importado",
          metadata: { accounts: accounts, transactions: created, duplicates: duplicates }
        )
      end
    end
  end
end
