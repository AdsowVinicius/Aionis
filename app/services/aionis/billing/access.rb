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

        counted ? used(kind) <= limit(kind) : used(kind) < limit(kind)
      end

      def active? = !Billing.enabled? || subscription.nil? || subscription.access?

      def limit(kind)
        return Billing.config["trial_#{kind}"] if subscription.trial?

        plan = subscription.effective_plan
        (kind == :documents ? plan.max_documents_month : plan.max_whatsapp_messages_month) || Float::INFINITY
      end

      # No teste conta desde o início; depois, por mês do calendário.
      def used(kind)
        since = subscription&.trial? ? subscription.starts_at : Time.current.beginning_of_month
        if kind == :documents
          @workspace.documents.where(created_at: since..).count
        else
          @workspace.incoming_messages.where(created_at: since..).count +
            @workspace.agent_messages.where(channel: "portal", role: "user", created_at: since..).count
        end
      end
    end
  end
end
