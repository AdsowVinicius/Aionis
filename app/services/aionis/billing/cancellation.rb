# frozen_string_literal: true

module Aionis
  module Billing
    # Cancelar para a renovação. O acesso continua até o fim do período pago.
    class Cancellation
      def self.call(subscription)
        if subscription.card?
          result = Aionis::Integrations.payments.update_subscription(subscription.mp_preapproval_id, status: "cancelled")
          return false unless result.success?
        end

        # A troca agendada fica: o fim do período foi pago pelo preço do plano menor.
        subscription.update!(status: "canceled", canceled_at: Time.current)
        AuditLog.log(action: "update", origin: "user", workspace: subscription.workspace,
                     reason: "Assinatura cancelada pelo cliente")
        true
      end
    end
  end
end
