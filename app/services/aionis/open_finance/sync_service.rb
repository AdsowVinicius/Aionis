# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Sincroniza contas e movimentações de uma conexão ativa e dispara a
    # conciliação. Não duplica: nem entre sincronizações, nem com o que já veio
    # por OFX (StatementImporter). Quem confere plano e chave geral é o job.
    class SyncService
      LOOKBACK_DAYS = 90

      def self.call(consent, account_id: nil) = new(consent, account_id: account_id).call

      def initialize(consent, account_id: nil)
        @consent    = consent
        @workspace  = consent.workspace
        @account_id = account_id
      end

      def call
        return empty unless @consent.active? && @consent.external_id.present?

        result = TransientError.check!(provider.fetch_accounts(consent_id: @consent.external_id))
        return empty unless result.success?

        accounts = Array(result.data["accounts"])
        accounts = accounts.select { |a| a["external_id"] == @account_id } if @account_id

        counts = accounts.filter_map { |attrs| sync_account(attrs) }
        tx_count = counts.sum

        @consent.update!(last_synced_at: Time.current)
        audit(counts.size, tx_count)
        { accounts: counts.size, transactions: tx_count }
      end

      private

      # Quantas movimentações novas; nil = conta não sincronizada.
      def sync_account(attrs)
        return if attrs["currency"].present? && attrs["currency"] != "BRL"

        rows = fetch_rows(attrs["external_id"]) or return

        # O mesmo número de conta pode ser importado por OFX ao mesmo tempo.
        outcome = @workspace.with_lock do
          account = resolve_account(attrs, rows) or next
          StatementImporter.call(account, rows, source: :api)
        end
        return unless outcome

        (outcome.created + outcome.changed).sort_by { |t| [ t.posted_on, t.id ] }
                                           .each { |t| Reconciler.call(t) }
        outcome.created.size
      end

      def fetch_rows(account_id)
        result = TransientError.check!(provider.fetch_transactions(
          account_id: account_id,
          from:       LOOKBACK_DAYS.days.ago.to_date.iso8601,
          to:         Date.current.iso8601
        ))
        return unless result.success?

        Array(result.data["transactions"]).map do |attrs|
          StatementImporter::Row.new(
            key: attrs["external_id"], amount_cents: attrs["amount_cents"], direction: attrs["direction"],
            posted_on: parse_date(attrs["date"]), description: attrs["description"], raw: attrs["raw"]
          )
        end
      end

      # nil = a conta já é atualizada por outra conexão ativa.
      def resolve_account(attrs, rows)
        account = @consent.bank_accounts.find_by(external_id: attrs["external_id"])
        account ||= adopt(attrs, rows)
        return if account == :covered

        account ||= @consent.bank_accounts.new(external_id: attrs["external_id"], workspace: @workspace)
        account.assign_attributes(
          name:           attrs["name"],
          institution:    attrs["institution"].presence || @consent.institution_name || account.institution,
          bank_code:      AccountIdentity.normalize_bank_code(attrs["bank_code"]) || account.bank_code,
          branch:         attrs["branch"],
          number:         attrs["number"],
          kind:           attrs["kind"],
          currency:       "BRL",
          balance_cents:  attrs["balance_cents"],
          last_synced_at: Time.current
        )
        account.save!
        account
      end

      # A mesma conta já conhecida por OFX ou por uma conexão antiga.
      def adopt(attrs, rows)
        identity = AccountIdentity.new(bank_code: attrs["bank_code"], branch: attrs["branch"],
                                       number: attrs["number"], kind: attrs["kind"])
        matcher = AccountMatcher.new(@workspace)
        matches = matcher.by_identity(identity).reject { |a| a.consent_id == @consent.id }
        return :covered if matches.any? { |a| a.consent&.active? }

        account = matches.first ||
                  matcher.by_overlap(identity, rows, @workspace.bank_accounts.where(consent_id: nil).to_a)
        return unless account

        # Os ids mudam a cada conexão: as movimentações voltam a casar por valor e data.
        account.bank_transactions.update_all(api_key: nil)
        account.assign_attributes(consent: @consent, external_id: attrs["external_id"], source: "open_finance")
        account
      end

      def provider = Aionis::Integrations.open_finance

      def audit(accounts, transactions)
        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: @workspace, provider: @consent.provider,
          reason: "Sincronização Open Finance",
          metadata: { consent_id: @consent.id, accounts: accounts, transactions: transactions }
        )
      end

      def parse_date(str) = (Date.parse(str.to_s) rescue nil)
      def empty           = { accounts: 0, transactions: 0 }
    end
  end
end
