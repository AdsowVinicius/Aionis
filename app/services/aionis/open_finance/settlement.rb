# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Par confirmado com uma conta em aberto: o extrato prova o pagamento, então a
    # conta recebe baixa. Com valor menor que o que falta, o usuário diz se foi o
    # total (a diferença fica registrada) ou só uma parte (a conta segue aberta).
    # Rejeitar o par devolve à conta o que aquele movimento tinha pago.
    module Settlement
      MARK      = "deu baixa na conta em aberto"
      NET_MARK  = "deu baixa e registrou a diferença"
      PART_MARK = "pagou parte da conta"
      MARKS     = [ MARK, NET_MARK, PART_MARK ].freeze
      # "net": foi o total; "partial": foi uma parte.
      MODES = %w[net partial].freeze

      def self.apply(match, mode: nil)
        ft   = match.financial_transaction
        bank = match.bank_transaction
        paid = bank.amount_cents

        ft.with_lock do
          next unless ft.settlement_open?

          remaining = ft.remaining_cents
          # Valor menor nunca baixa sem o usuário dizer o que é.
          next if paid > remaining || (paid < remaining && !MODES.include?(mode))

          # Conta sem nada pago: baixas de antes de ela ser reaberta não valem mais.
          applied(ft).update_all(applied_cents: nil) if ft.paid_cents.nil?

          total  = ft.paid_cents.to_i + paid
          closes = paid == remaining || mode == "net"
          ft.update!(
            # De uma vez e pelo valor da conta: nada a guardar além da baixa.
            paid_cents:        (total unless ft.paid_cents.nil? && total == ft.amount_cents),
            settlement_status: closes ? "settled" : "open",
            settled_on:        (paid_on(ft, bank) if closes),
            status:            "confirmed"
          )

          mark = if !closes then PART_MARK
          elsif total < ft.amount_cents then NET_MARK
          else MARK
          end
          match.update!(applied_cents: paid, reasons: match.reasons + [ mark ])
        end
      end

      def self.undo(match)
        return if match.applied_cents.nil?

        ft = match.financial_transaction
        ft.with_lock do
          if ft.settlement_open? || ft.settlement_settled?
            rest = applied(ft).confirmed.where.not(id: match.id).sum(:applied_cents)
            ft.update!(paid_cents: (rest if rest.positive?), settlement_status: "open", settled_on: nil)
          end
          match.update!(applied_cents: nil, reasons: match.reasons - MARKS)
        end
      end

      def self.applied(ft)
        ReconciliationMatch.where(financial_transaction_id: ft.id).where.not(applied_cents: nil)
      end

      # Data da última movimentação que pagou a conta.
      def self.paid_on(ft, bank)
        earlier = applied(ft).joins(:bank_transaction).maximum("bank_transactions.posted_on")
        [ earlier, bank.posted_on ].compact.max || Date.current
      end
      private_class_method :applied, :paid_on
    end
  end
end
