# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Processa uma notificação do provedor. Pode rodar mais de uma vez para o
    # mesmo evento sem duplicar nada.
    class EventHandler
      def self.call(event) = new(event).call

      def initialize(event)
        @event = event
        @data  = event.payload
      end

      def call
        return unless Availability.switched_on?

        case @event.kind
        when "connection_deleted" then deleted
        when "connection_changed" then changed
        when "transactions_changed" then sync(account_id: @data["account_id"])
        when "transactions_deleted"
          TransactionRemoval.call(consent, @data["transaction_ids"]) if consent
        end
      end

      private

      def consent
        return @consent if defined?(@consent)

        @consent = Consent.find_by(provider: @event.provider, external_id: @data["connection_id"])
      end

      def deleted
        return unless consent

        ConsentService.new(consent.workspace).mark_revoked(consent, "Conexão apagada no provedor")
      end

      def changed
        return claim_new unless consent
        return if consent.revoked? || !plan_ok?

        Connection.refresh(consent)
        sync
      end

      # Cliente fechou a página antes de o navegador avisar o Aionis. Só vale se
      # alguém desse espaço pediu para conectar há pouco: um aviso de outro
      # ambiente com a mesma conta da Pluggy não cria conexão aqui.
      def claim_new
        id = Aionis::Integrations.open_finance.workspace_id_from(@data["owner_reference"])
        workspace = id && Workspace.find_by(id: id)
        return unless workspace&.consents&.pending&.where(external_id: nil, updated_at: 1.day.ago..)&.exists?

        outcome = Connection.claim(workspace, @data["connection_id"])
        SyncService.call(outcome.consent) if outcome.ok?
      end

      def sync(account_id: nil)
        return unless consent && plan_ok?

        SyncService.call(consent, account_id: account_id)
      end

      def plan_ok?
        return true if Availability.plan_allows?(consent.workspace)

        Enforcer.call(consent.workspace)
        false
      end
    end
  end
end
