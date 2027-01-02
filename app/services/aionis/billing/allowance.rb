# frozen_string_literal: true

module Aionis
  module Billing
    # Quantos espaços a conta pode ter e quais deles o plano principal inclui.
    #
    # Plano principal = a assinatura ativa de maior valor do dono. Os espaços sem
    # assinatura própria, do mesmo perfil ou menor, entram nele até o limite do
    # plano e dividem os mesmos documentos e mensagens.
    class Allowance
      # Espaço cuja assinatura paga um uso deste, hoje.
      def self.payer_id(workspace)
        return workspace.id if !Billing.enabled? || workspace.subscription&.access?

        new(workspace.owner).covering(workspace)&.workspace_id || workspace.id
      end

      def initialize(owner)
        @owner = owner
      end

      def main
        return @main if defined?(@main)

        live = workspaces.filter_map(&:subscription).select(&:access?)
        @main = live.max_by { |sub| [ sub.trial? ? 0 : 1, sub.effective_plan.monthly_price_cents, -sub.id ] }
      end

      def limit = main ? main.effective_plan.max_workspaces : 1
      def used = workspaces.size
      def room? = used < limit

      # Espaços que o plano principal inclui além do próprio: os mais antigos primeiro.
      def included
        return [] unless main

        plan = main.effective_plan
        workspaces.reject { |workspace| workspace.subscription&.access? }
                  .select { |workspace| plan.available_to?(workspace.kind) }
                  .first(plan.max_workspaces - 1)
      end

      # Assinatura que vale para um espaço sem assinatura própria (ou nil).
      def covering(workspace) = (main if included.any? { |other| other.id == workspace.id })

      private

      def workspaces
        @workspaces ||= @owner.owned_workspaces.includes(subscription: [ :plan, :next_plan ]).order(:created_at, :id).to_a
      end
    end
  end
end
