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

      # A que vale: a própria, se dá acesso; senão a do plano que inclui este espaço.
      def effective
        return @effective if defined?(@effective)

        own = subscription
        @effective = if !Billing.enabled? || own.nil? || own.access?
          own
        else
          allowance.covering(@workspace) || own
        end
      end

      # Espaço cujo plano inclui este, ou nil quando ele tem o próprio.
      def included_in
        effective.workspace if effective && effective != subscription
      end

      # kind: :documents ou :messages. `counted` = o item atual já está gravado.
      def allows?(kind, counted: false)
        return true unless Billing.enabled? && effective
        return false unless effective.access?
        return false if kind == :messages && effective.trial? && trial_budget_spent?(counted)

        counted ? used(kind) <= limit(kind) : used(kind) < limit(kind)
      end

      def active? = !Billing.enabled? || effective.nil? || effective.access?

      # O número do WhatsApp já fez um teste em outra conta.
      def trial_phone_reused?
        Billing.enabled? && effective&.trial? && TrialPhone.used_by_other?(@workspace)
      end

      def limit(kind)
        return Billing.config["trial_#{kind}"] if effective.trial?

        plan = effective.effective_plan
        (kind == :documents ? plan.max_documents_month : plan.max_whatsapp_messages_month) || Float::INFINITY
      end

      # No teste conta desde o início; depois, por mês do calendário. Conta o que
      # este plano pagou, inclusive pelos outros espaços que ele inclui.
      def used(kind)
        since = effective&.trial? ? effective.starts_at : Time.current.beginning_of_month
        payer = Billing.enabled? && effective ? effective.workspace_id : @workspace.id
        BillingUsageEvent.where(billed_workspace_id: payer, kind: kind.to_s, created_at: since..).count
      end

      # Consumo de todos os testes grátis no mês (usado no teto e no painel).
      def self.trial_usage_this_month
        BillingUsageEvent.where(created_at: Time.current.beginning_of_month..)
                         .where(billed_workspace_id: Subscription.trial.select(:workspace_id))
      end

      private

      def allowance = @allowance ||= Allowance.new(@workspace.owner)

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
