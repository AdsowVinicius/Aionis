# frozen_string_literal: true

module Aionis
  module Billing
    # Antes de apagar um espaço: nada pode continuar sendo cobrado no cartão.
    module Teardown
      def self.call(workspace)
        provider = Aionis::Integrations.payments
        open = workspace.billing_checkouts.where(payment_method: "card", status: %w[pending approved])
                        .where.not(provider_id: [ nil, "" ])

        open.all? do |checkout|
          found = provider.fetch_subscription(checkout.provider_id)
          stopped = found.success? &&
                    (found.data["status"] == "cancelled" ||
                     provider.update_subscription(checkout.provider_id, status: "cancelled").success?)
          # Compra que nem chegou a ser autorizada não impede a exclusão.
          stopped || checkout.pending?
        end
      end
    end
  end
end
