# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Depois de mudança na assinatura: encerra conexões que o plano não cobre.
    class EnforcePlanJob < ApplicationJob
      queue_as :default
      retry_on Aionis::OpenFinance::TransientError, wait: :polynomially_longer, attempts: 8

      def perform(workspace_id)
        workspace = Workspace.find_by(id: workspace_id)
        return unless workspace

        raise TransientError, "provedor não confirmou a revogação" unless Enforcer.call(workspace)
      end
    end
  end
end
