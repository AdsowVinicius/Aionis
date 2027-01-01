# frozen_string_literal: true

module Aionis
  module Billing
    # O que o workspace ainda pode usar. Só o que custa dinheiro é limitado
    # (leitura de documento e mensagens ao assistente): consultar os próprios
    # dados e lançar manualmente nunca bloqueia.
    class Access
      def initialize(workspace)
        @workspace = workspace
      end

      def subscription
        return @subscription if defined?(@subscription)

        @subscription = Billing.enabled? ? Trial.ensure!(@workspace) : @workspace.subscription
      end

      # kind: :documents ou :messages. `counted` = o item atual já está gravado.
      def allows?(kind, counted: false)
        return true unless Billing.enabled? && subscription
        return false unless subscription.access?
        return false if kind == :messages && subscription.trial? && trial_budget_spent?(counted)

        counted ? used(kind) <= limit(kind) : used(kind) < limit(kind)
      end

      def active? = !Billing.enabled? || subscription.nil? || subscription.access?

      # O número do WhatsApp já fez um teste em outra conta.
      def trial_phone_reused?
        Billing.enabled? && subscription&.trial? && TrialPhone.used_by_other?(@workspace)
      end

      def limit(kind)
        return Billing.config["trial_#{kind}"] if subscription.trial?

        plan = subscription.effective_plan
        (kind == :documents ? plan.max_documents_month : plan.max_whatsapp_messages_month) || Float::INFINITY
      end

      # No teste conta desde o início; depois, por mês do calendário.
      def used(kind)
        since = subscription&.trial? ? subscription.starts_at : Time.current.beginning_of_month
        @workspace.billing_usage_events.where(kind: kind.to_s, created_at: since..).count
      end

      # Consumo de todos os testes grátis no mês (usado no teto e no painel).
      def self.trial_usage_this_month
        BillingUsageEvent.where(created_at: Time.current.beginning_of_month..)
                         .where(workspace_id: Subscription.trial.select(:workspace_id))
      end

      private

      # Teto somado de todos os testes no mês: protege o caixa de abuso.
      def trial_budget_spent?(counted)
        budget = Billing.config["trial_budget_messages_month"]
        return false unless budget

        spent = self.class.trial_usage_this_month.where(kind: "messages").count
        counted ? spent > budget : spent >= budget
      end
    end
  end
end
