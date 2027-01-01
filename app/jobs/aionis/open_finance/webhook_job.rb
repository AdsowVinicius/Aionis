# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Notificação do provedor, fora da requisição do webhook.
    class WebhookJob < ApplicationJob
      queue_as :default
      retry_on Aionis::OpenFinance::TransientError, wait: :polynomially_longer, attempts: 5

      def perform(event_id)
        event = OpenFinanceEvent.find_by(id: event_id)
        return if event.nil? || event.processed?

        EventHandler.call(event)
        event.update!(processed_at: Time.current)
        OpenFinanceEvent.purge_old!
      end
    end
  end
end
