# frozen_string_literal: true

module Aionis
  module OpenFinance
    # O banco apagou movimentações (o provedor avisou). O que também veio por OFX
    # fica; o resto sai, junto com as conciliações.
    module TransactionRemoval
      def self.call(consent, ids)
        return 0 if ids.blank?

        scope = BankTransaction.where(workspace_id: consent.workspace_id, api_key: ids,
                                      bank_account_id: consent.bank_accounts.select(:id))
        scope.to_a.each do |transaction|
          transaction.ofx_key ? transaction.update!(api_key: nil) : transaction.destroy!
        end.size
      end
    end
  end
end
