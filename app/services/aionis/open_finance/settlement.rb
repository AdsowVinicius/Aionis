# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Par confirmado com uma conta em aberto: o extrato prova o pagamento, então a
    # conta recebe baixa. Rejeitar o par desfaz a baixa que ele deu.
    module Settlement
      MARK = "deu baixa na conta em aberto"

      def self.apply(match)
        ft = match.financial_transaction
        return unless ft.settlement_open?

        ft.update!(settlement_status: "settled", status: "confirmed",
                   settled_on: match.bank_transaction.posted_on || Date.current)
        match.update!(reasons: match.reasons + [ MARK ])
      end

      def self.undo(match)
        ft = match.financial_transaction
        return unless match.reasons.include?(MARK) && ft.settlement_settled?

        ft.update!(settlement_status: "open", settled_on: nil)
        match.update!(reasons: match.reasons - [ MARK ])
      end
    end
  end
end
