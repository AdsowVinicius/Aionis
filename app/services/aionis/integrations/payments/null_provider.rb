# frozen_string_literal: true

module Aionis
  module Integrations
    module Payments
      # Sem meio de pagamento: nada é cobrado nem bloqueado.
      class NullProvider < Base
        def create_subscription(_attrs, key: nil)    = unavailable
        def update_subscription(_id, _attrs)         = unavailable
        def fetch_subscription(_id)                  = unavailable
        def create_preference(_attrs, key: nil)      = unavailable
        def fetch_payment(_id)                       = unavailable
        def fetch_authorized_payment(_id)            = unavailable
        def search_authorized_payments(_preapproval) = unavailable
        def search_payments(_external_reference)      = unavailable
      end
    end
  end
end
