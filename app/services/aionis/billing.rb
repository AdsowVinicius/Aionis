# frozen_string_literal: true

module Aionis
  # Cobrança das assinaturas do próprio Aionis. Só existe quando há um meio de
  # pagamento configurado: sem ele nada é cobrado nem bloqueado (beta aberto).
  module Billing
    def self.enabled? = Aionis::Integrations.payments.configured?

    def self.config
      @config ||= YAML.load_file(Rails.root.join("config", "aionis", "billing.yml"))
    end

    def self.founder_slots_left
      [ config["founder_slots"] - Subscription.where.not(founder_until: nil).count, 0 ].max
    end

    # Até quando vale, medido em tempo do plano novo, o que o cliente já tem:
    # o fim do teste, ou o período pago convertido pelo preço de tabela
    # (tempo de um plano barato não vira o mesmo tempo de um plano caro).
    def self.free_until(subscription, plan, now = Time.current)
      unless subscription.paid_period?
        return subscription.trial_ends_at if subscription.trial_ends_at&.future?

        return nil
      end

      switch = subscription.next_plan_at
      segments =
        if subscription.next_plan && switch && switch > now && switch < subscription.ends_at
          [ [ subscription.plan, switch - now ], [ subscription.next_plan, subscription.ends_at - switch ] ]
        else
          [ [ subscription.effective_plan, subscription.ends_at - now ] ]
        end
      now + segments.sum { |from, seconds| seconds * [ from.monthly_price_cents.fdiv(plan.monthly_price_cents), 1.0 ].min }
    end

    # Compra de teste: Pix de um mês com valor baixo, só nos workspaces de conta
    # admin. Cliente nenhum é afetado. Desliga apagando a chave em billing.yml.
    def self.test_price_for(workspace)
      cents = config["owner_test_price_cents"].to_i
      cents if cents.positive? && workspace.owner.admin?
    end

    # Preço mensal que ESTA assinatura pagaria pelo plano.
    def self.price_for(subscription, plan)
      founder =
        if subscription&.founder_until
          subscription.founder_until.future?
        else
          founder_slots_left.positive?
        end
      founder && plan.founder_price_cents ? plan.founder_price_cents : plan.monthly_price_cents
    end
  end
end
