# frozen_string_literal: true

module Aionis
  module Billing
    # Garante a assinatura do workspace. O teste grátis é um por PESSOA: criar
    # outro workspace (ou apagar e recriar) não começa um teste novo.
    class Trial
      PLAN_FOR_KIND = { "cpf" => "cpf", "mei" => "mei", "empresa" => "empresa" }.freeze

      def self.ensure!(workspace)
        return workspace.subscription if workspace.subscription

        # Sem o plano do perfil cadastrado, vale o mais barato: sem assinatura
        # nenhuma, nada seria limitado.
        plan = Plan.find_by(slug: PLAN_FOR_KIND[workspace.kind]) || Plan.for_sale.first
        return nil unless plan

        owner = workspace.owner
        owner.with_lock do
          now = Time.current
          if owner.trial_started_at.nil?
            owner.update_columns(trial_started_at: now)
            workspace.create_subscription!(plan: plan, status: "trial", starts_at: now,
                                           trial_ends_at: now + Billing.config["trial_days"].days)
          else
            workspace.create_subscription!(plan: plan, status: "expired", starts_at: now)
          end
        end
      rescue ActiveRecord::RecordNotUnique
        workspace.reload.subscription
      end
    end
  end
end
