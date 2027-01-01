# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Decisão do usuário sobre a conciliação: confirmar ou rejeitar uma sugestão
    # (ReconciliationMatch), ou ligar à mão uma movimentação a uma conta em
    # aberto. Regra fora do controller; audita cada decisão.
    class ReconciliationReview
      # A mensagem vai para o usuário.
      class Error < StandardError; end

      MANUAL = "ligado por você"

      # mode (valor menor que o que falta): "net" baixa e registra a diferença,
      # "partial" deixa a conta aberta pelo restante.
      def self.confirm(match, mode: nil) = new(match).confirm(mode)
      def self.reject(match)             = new(match).reject

      def self.link(bank_transaction, financial_transaction, mode: nil)
        ApplicationRecord.transaction do
          check_link!(bank_transaction.lock!, financial_transaction)
          match = ReconciliationMatch.find_or_initialize_by(
            workspace_id:             bank_transaction.workspace_id,
            bank_transaction_id:      bank_transaction.id,
            financial_transaction_id: financial_transaction.id
          )
          match.update!(status: "suggested", matched_by: "user", score: 100, reasons: [ MANUAL ])
          confirm(match, mode: mode)
        end
      end

      def self.check_link!(bank, ft)
        raise Error, "Esta movimentação já está ligada a um lançamento." unless bank.pending?
        raise Error, "Escolha uma conta em aberto." unless ft.settlement_open?
        unless ft.kind == bank.financial_kind
          raise Error, "Dinheiro que entrou só baixa conta a receber; dinheiro que saiu, conta a pagar."
        end
        if bank.direction == "credit" && bank.bank_account.credit_card?
          raise Error, "No cartão, crédito é pagamento da fatura ou estorno."
        end
      end
      private_class_method :check_link!

      def initialize(match)
        @match = match
      end

      def confirm(mode = nil)
        ApplicationRecord.transaction do
          @match.lock!
          next @match if @match.confirmed? # clique repetido

          bt = @match.bank_transaction.lock!
          ft = @match.financial_transaction.lock!
          check!(bt, ft, mode)

          @match.update!(status: "confirmed", matched_by: "user")
          bt.update!(reconciliation_status: "matched", financial_transaction: ft)
          Settlement.apply(@match, mode: mode)
          audit("Conciliação confirmada pelo usuário")
          Reconciler.release_competing(@match)
          @match
        end
      end

      def reject
        ApplicationRecord.transaction do
          @match.lock!
          @match.update!(status: "rejected", matched_by: "user")
          bt = @match.bank_transaction
          # Se a transação estava conciliada por ESTA sugestão, volta a pendente.
          if bt.financial_transaction_id == @match.financial_transaction_id
            bt.update!(reconciliation_status: "pending", financial_transaction: nil)
          end
          Settlement.undo(@match)
          audit("Conciliação rejeitada pelo usuário")
          @match
        end
      end

      private

      def check!(bt, ft, mode)
        raise Error, "Esta sugestão já foi rejeitada." unless @match.suggested?
        raise Error, "Esta movimentação já está ligada a outro lançamento." if bt.matched? && bt.financial_transaction_id != ft.id
        raise Error, "Este lançamento foi cancelado." if ft.cancelled? || ft.settlement_cancelled?

        if ft.settlement_open?
          if bt.amount_cents > ft.remaining_cents
            raise Error, "Falta só #{brl(ft.remaining_cents)} nesta conta, menos que o valor do banco."
          end
          if bt.amount_cents < ft.remaining_cents && !Settlement::MODES.include?(mode)
            raise Error, "Diga se este valor foi o total da conta ou só uma parte."
          end
        elsif bt.amount_cents != ft.amount_cents
          raise Error, "Esta conta já foi baixada."
        end
      end

      def brl(cents)
        ActiveSupport::NumberHelper.number_to_currency(cents / 100.0, unit: "R$", separator: ",", delimiter: ".")
      end

      def audit(reason)
        ft = @match.financial_transaction
        AuditLog.log(
          action: "integration", origin: "integration",
          workspace: @match.workspace, provider: "open_finance",
          financial_transaction: ft,
          confidence: @match.score,
          reason: reason,
          metadata: {
            reconciliation_match_id: @match.id,
            bank_transaction_id: @match.bank_transaction_id, score: @match.score,
            applied_cents: @match.applied_cents,
            difference_cents: ft.difference_cents
          }
        )
      end
    end
  end
end
