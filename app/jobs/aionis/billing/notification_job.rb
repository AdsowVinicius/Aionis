# frozen_string_literal: true

module Aionis
  module Billing
    # Notificação do Mercado Pago, fora da requisição do webhook.
    class NotificationJob < ApplicationJob
      queue_as :default

      def perform(type, id)
        case type
        when "subscription_preapproval", "preapproval"                 then Sync.subscription(id)
        when "subscription_authorized_payment", "authorized_payment"   then Sync.authorized_payment(id)
        when "payment"                                                 then Sync.payment(id)
        end
      end
    end
  end
end
