# frozen_string_literal: true

module Aionis
  module Billing
    # Plano liberado pelo dono do Aionis, sem cobrança (conta de teste, parceiro).
    # Não gera pagamento, não conta como venda e não gasta vaga de fundador.
    # Nunca passa por cima de quem está pagando.
    class Courtesy
      Outcome = Struct.new(:subscription, :error, keyword_init: true)

      METHOD = "courtesy"

      def self.call(workspace:, plan:, days: 365, now: Time.current)
        return Outcome.new(error: "Plano não encontrado.") unless plan
        return Outcome.new(error: "Informe uma quantidade de dias maior que zero.") unless days.to_i.positive?

        sub = workspace.subscription || workspace.build_subscription
        if sub.persisted? && (sub.paid_period? || (sub.card? && !sub.canceled?))
          return Outcome.new(error: "Este espaço já tem uma assinatura paga; nada foi alterado.")
        end

        sub.assign_attributes(plan: plan, status: "active", billing_method: METHOD, price_cents: 0,
                              starts_at: now, ends_at: now + days.to_i.days, next_plan: nil, next_plan_at: nil,
                              mp_preapproval_id: nil, founder_until: nil, canceled_at: nil)
        sub.save!
        Outcome.new(subscription: sub)
      end
    end
  end
end
