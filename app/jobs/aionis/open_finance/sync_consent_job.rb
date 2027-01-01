# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Sincroniza uma conexão em segundo plano (contas, movimentações, conciliação).
    class SyncConsentJob < ApplicationJob
      queue_as :default
      retry_on Aionis::OpenFinance::TransientError, wait: :polynomially_longer, attempts: 5

      def perform(consent_id)
        consent = Consent.find_by(id: consent_id)
        return unless consent && Availability.switched_on?

        unless Availability.plan_allows?(consent.workspace)
          Enforcer.call(consent.workspace)
          return
        end

        Aionis::OpenFinance::SyncService.call(consent)
      end
    end
  end
end
