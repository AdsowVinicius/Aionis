# frozen_string_literal: true

module Aionis
  module Integrations
    module Payments
      # Contrato do meio de pagamento das assinaturas do Aionis. Todos devolvem Result.
      class Base < Aionis::Integrations::BaseProvider
        def create_subscription(_attrs, key: nil)    = not_implemented!(__method__)
        def update_subscription(_id, _attrs)         = not_implemented!(__method__)
        def fetch_subscription(_id)                  = not_implemented!(__method__)
        def create_preference(_attrs, key: nil)      = not_implemented!(__method__)
        def fetch_payment(_id)                       = not_implemented!(__method__)
        def fetch_authorized_payment(_id)            = not_implemented!(__method__)
        def search_authorized_payments(_preapproval) = not_implemented!(__method__)
        def search_payments(_external_reference)      = not_implemented!(__method__)
        def valid_signature?(signature:, request_id:, data_id:) = false
      end
    end
  end
end
