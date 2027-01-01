# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Encerra no provedor as conexões que não podem continuar: plano cancelado,
    # vencido ou rebaixado, e espaço apagado. Quem cancela mantém o acesso (e a
    # conexão) até o fim do período já pago.
    #
    # A chave geral e o provedor desconfigurado NÃO revogam nada: desligar é
    # reversível.
    module Enforcer
      class << self
        # true = nada a fazer ou tudo revogado.
        def call(workspace)
          # Sem cobrança ligada não há plano para comparar.
          return true unless Aionis::Billing.enabled?
          return true if Availability.plan_allows?(workspace)

          disconnect_all(workspace, reason: "Conexão encerrada: o plano atual não inclui Open Finance")
        end

        def disconnect_all(workspace, reason: "Conexão encerrada")
          service = ConsentService.new(workspace)
          workspace.consents.connected.to_a.map { |consent| service.revoke(consent, reason: reason) }.all?
        end

        # Rotina diária: períodos pagos que venceram não geram evento nenhum.
        def all
          Workspace.where(id: Consent.connected.select(:workspace_id)).find_each { |workspace| call(workspace) }
        end
      end
    end
  end
end
