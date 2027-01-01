# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Concilia movimentações recém-importadas (em segundo plano quando são muitas).
    class ReconcileJob < ApplicationJob
      queue_as :default

      def perform(workspace_id, transaction_ids)
        BankTransaction.where(workspace_id: workspace_id, id: transaction_ids)
                       .order(:posted_on, :id)
                       .each { |t| Aionis::OpenFinance::Reconciler.call(t) }
      end
    end
  end
end
