# frozen_string_literal: true

module Aionis
  module Integrations
    module OpenFinance
      # Provedor padrão: Open Finance desligado. Nenhuma chamada externa.
      class NullProvider < Base
        def create_consent(workspace_id:, redirect_url:, connection_id: nil) = unavailable
        def fetch_connection(consent_id:)                  = unavailable
        def fetch_accounts(consent_id:)                    = unavailable
        def fetch_transactions(account_id:, from:, to:)    = unavailable
        def revoke_consent(consent_id:)                    = unavailable
      end
    end
  end
end
