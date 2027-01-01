# frozen_string_literal: true

module Aionis
  module Billing
    # Notificação do Mercado Pago, fora da requisição do webhook.
    class NotificationJob < ApplicationJob
      queue_as :default

      # O webhook já respondeu 200: se o Mercado Pago falhar agora, ele não reenvia.
      # Repetir é seguro — o Sync não registra o mesmo pagamento duas vezes.
      retry_on Sync::Unavailable, attempts: 8, wait: :polynomially_longer

      def perform(type, id)
        Sync.raising_when_unavailable do
          case type
          when "subscription_preapproval", "preapproval"               then Sync.subscription(id)
          when "subscription_authorized_payment", "authorized_payment" then Sync.authorized_payment(id)
          when "payment"                                               then Sync.payment(id)
          end
        end
      end
    end
  end
end
