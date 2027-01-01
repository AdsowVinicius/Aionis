# frozen_string_literal: true

require "set"

module Aionis
  module OpenFinance
    # Concilia uma BankTransaction com um FinancialTransaction do workspace.
    #
    # Score (0..100): valor idêntico (55) + proximidade de data (0..30) +
    # semelhança de descrição (15). Faixas:
    #   >= 85  conciliação automática (match confirmado)
    #   60-84  sugestão (requer confirmação do usuário)
    #   < 60   sem match
    #
    # Sem par de valor idêntico, um valor menor que o de uma conta em aberto pode
    # ser sugerido (pagamento líquido ou em parte). Valor diferente do da conta
    # nunca é confirmado sozinho.
    class Reconciler
      AUTO_CONFIRM_MIN = 85
      SUGGEST_MIN      = 60
      DATE_WINDOW      = 5 # dias
      # Conta em aberto: aceita pagamento atrasado ou adiantado em relação ao vencimento.
      LATE_DAYS        = 30
      EARLY_DAYS       = 15
      # Quanto da conta, no mínimo, um valor menor precisa cobrir para parecer um
      # pagamento líquido (retenção ou split payment) quando o banco não a cita.
      NET_MIN_RATIO    = 0.70

      STOPWORDS = %w[de da do das dos com para por pix ted doc pagamento compra
                     conta valor ref referente transferencia deposito debito credito].to_set.freeze
      # Palavras comuns demais para, sozinhas, ligarem um valor diferente a uma conta.
      WEAK_WORDS = %w[ltda eireli comercio servicos servico boleto nota fiscal fatura parcela
                      mensalidade recebido recebimento enviado banco venda].to_set.freeze

      def self.call(bank_transaction) = new(bank_transaction).call

      # Confirmado um par, as outras sugestões com a mesma movimentação ou o mesmo
      # lançamento deixam de valer; as movimentações liberadas procuram outro.
      def self.release_competing(match)
        others = ReconciliationMatch.suggested.where(workspace_id: match.workspace_id).where.not(id: match.id)
        others = others.where(bank_transaction_id: match.bank_transaction_id)
                       .or(others.where(financial_transaction_id: match.financial_transaction_id))
        freed = others.map(&:bank_transaction_id).uniq - [ match.bank_transaction_id ]
        others.delete_all
        BankTransaction.where(id: freed, workspace_id: match.workspace_id).find_each { |bt| call(bt) }
      end

      def initialize(bank_transaction)
        @bt        = bank_transaction
        @workspace = bank_transaction.workspace
      end

      def call
        return if @bt.matched? || @bt.ignored?
        # No cartão, crédito é pagamento da fatura ou estorno, não receita.
        return if @bt.direction == "credit" && @bt.bank_account.credit_card?

        ft, score, reasons = best_candidate
        ft, score, reasons = best_smaller_candidate if ft.nil? || score < SUGGEST_MIN
        return if ft.nil? || score < SUGGEST_MIN

        create_match(ft, score, reasons)
      end

      private

      def best_candidate
        best = nil
        candidates.each do |ft|
          score, reasons = score_for(ft)
          best = [ft, score, reasons] if best.nil? || score > best[1]
        end
        best
      end

      # Mesmo valor do lançamento (ou do que falta, na conta paga em partes).
      def candidates
        scope = eligible.where("#{FinancialTransaction::OPEN_CENTS} = ?", @bt.amount_cents)
        scope = in_window(scope) if @bt.posted_on
        scope.to_a
      end

      def eligible
        @workspace.financial_transactions
                  .where(kind: @bt.financial_kind)
                  .where.not(id: closed_ft_ids)
                  .where.not(id: @bt.reconciliation_matches.rejected.select(:financial_transaction_id))
                  .where.not(status: "cancelled")
      end

      def in_window(scope)
        near = scope.where(transacted_on: (@bt.posted_on - DATE_WINDOW)..(@bt.posted_on + DATE_WINDOW))
        due  = scope.where(settlement_status: "open",
                           due_on: (@bt.posted_on - LATE_DAYS)..(@bt.posted_on + EARLY_DAYS))
        # As parcelas seguintes de uma conta já paga em parte não têm data certa.
        started = scope.where(settlement_status: "open").where.not(paid_cents: nil)
        near.or(due).or(started)
      end

      # Lançamento já conciliado só volta a ser candidato enquanto falta parte dele.
      def closed_ft_ids
        partial = @workspace.financial_transactions.settlement_open.where.not(paid_cents: nil)
        ReconciliationMatch.where(workspace_id: @workspace.id, status: "confirmed")
                           .where.not(financial_transaction_id: partial.select(:id))
                           .select(:financial_transaction_id)
      end

      # Conta em aberto à qual falta mais do que o banco mostra.
      def best_smaller_candidate
        return unless @bt.posted_on

        scope = in_window(eligible.settlement_open)
                .where("#{FinancialTransaction::OPEN_CENTS} > ?", @bt.amount_cents)
        scope.includes(:counterparty).filter_map { |ft| score_smaller(ft) }
             .max_by { |ft, score, _| [ score, -ft.remaining_cents ] }
      end

      # O valor não bate, então só vale com outro indício: o banco cita a conta, ou
      # o valor é o de um pagamento líquido perto da data.
      def score_smaller(ft)
        named = cites?(ft)
        days  = date_distance(ft)
        net   = @bt.amount_cents >= ft.remaining_cents * NET_MIN_RATIO
        return unless named || (net && days && days <= DATE_WINDOW)

        score   = SUGGEST_MIN
        reasons = [ ft.partially_paid? ? "valor menor que o que falta" : "valor menor que o da conta" ]
        case days
        when 0..2 then score += 10; reasons << "data próxima"
        when 3..DATE_WINDOW then score += 5; reasons << "data aproximada"
        end
        if named
          score += 12
          reasons << "descrição semelhante"
        end

        [ ft, [ score, AUTO_CONFIRM_MIN - 1 ].min, reasons ]
      end

      def cites?(ft)
        words = tokens("#{ft.description} #{ft.counterparty_name_snapshot} #{ft.counterparty&.name}")
        # Número solto e "CNPJ"/"CPF" (cadastro sem nome legível) não identificam ninguém.
        ((tokens(@bt.description) & words) - WEAK_WORDS).any? { |word| !word.match?(/\A(\d+|cnpj)\z/) }
      end

      def score_for(ft)
        score   = 55 # mesmo valor (filtro de candidato garante)
        reasons = [ ft.partially_paid? ? "valor igual ao que falta" : "valor idêntico" ]

        if (days = date_distance(ft))
          case days
          when 0    then score += 30; reasons << "mesma data"
          when 1..2 then score += 22; reasons << "data próxima"
          when 3..5 then score += 12; reasons << "data aproximada"
          else
            if ft.settlement_open?
              score += 8
              reasons << "conta em aberto no período"
            end
          end
        end

        if description_overlap?(ft)
          score += 15
          reasons << "descrição semelhante"
        end

        [[score, 100].min, reasons]
      end

      # Numa conta em aberto vale o que estiver mais perto: a emissão ou o vencimento.
      def date_distance(ft)
        return nil unless @bt.posted_on

        dates = [ ft.transacted_on, (ft.due_on if ft.settlement_open?) ].compact
        dates.map { |date| (date - @bt.posted_on).abs.to_i }.min
      end

      def description_overlap?(ft)
        bank_tokens  = tokens(@bt.description)
        ft_tokens    = tokens("#{ft.description} #{ft.counterparty_name_snapshot}")
        (bank_tokens & ft_tokens).any?
      end

      def tokens(text)
        I18n.transliterate(text.to_s.downcase)
            .split(/[^a-z0-9]+/)
            .reject { |t| t.length < 4 || STOPWORDS.include?(t) }
            .to_set
      end

      def create_match(ft, score, reasons)
        # Valor diferente do da conta (parte ou líquido) sempre passa pelo usuário.
        score  = [ score, AUTO_CONFIRM_MIN - 1 ].min if ft.partially_paid? || @bt.amount_cents != ft.amount_cents
        status = score >= AUTO_CONFIRM_MIN ? "confirmed" : "suggested"

        match = @workspace.reconciliation_matches.create!(
          bank_transaction:      @bt,
          financial_transaction: ft,
          score:                 score,
          status:                status,
          matched_by:            "system",
          reasons:               reasons
        )

        if status == "confirmed"
          @bt.update!(reconciliation_status: "matched", financial_transaction: ft)
          Settlement.apply(match)
          audit(match, ft)
          self.class.release_competing(match)
        end

        match
      end

      def audit(match, ft)
        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: @workspace, provider: "open_finance",
          financial_transaction: ft,
          confidence: match.score,
          reason: "Conciliação bancária automática",
          metadata: { bank_transaction_id: @bt.id, score: match.score, reasons: match.reasons }
        )
      end
    end
  end
end
