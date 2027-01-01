# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Quem pode conectar banco e manter conexões atualizando. Cada conexão custa
    # dinheiro ao Aionis: só com provedor configurado, plano que inclua Open
    # Finance e fora do teste grátis. A importação de OFX não depende disto.
    module Availability
      DEFAULT_MAX_CONNECTIONS = 3

      class << self
        # Chave geral: OPEN_FINANCE_ENABLED=false desliga tudo.
        def switched_on?
          ActiveModel::Type::Boolean.new.cast(ENV["OPEN_FINANCE_ENABLED"]) != false
        end

        def ready? = switched_on? && Aionis::Integrations.open_finance.configured?

        def plan_allows?(workspace)
          sub = Subscription.find_by(workspace_id: workspace.id)
          return false unless sub && !free_trial?(sub) && sub.access?

          sub.effective_plan.includes_open_finance?
        end

        def allowed?(workspace) = ready? && plan_allows?(workspace)

        def max_connections
          Integer(ENV["OPEN_FINANCE_MAX_CONNECTIONS"].presence || DEFAULT_MAX_CONNECTIONS, exception: false) ||
            DEFAULT_MAX_CONNECTIONS
        end

        def slot_free?(workspace) = workspace.consents.connected.count < max_connections

        private

        # Inclui quem já cadastrou o cartão mas ainda não pagou nada.
        def free_trial?(sub)
          sub.trial? || (sub.trial_ends_at&.future? && !sub.billing_payments.approved.exists?)
        end
      end
    end
  end
end
