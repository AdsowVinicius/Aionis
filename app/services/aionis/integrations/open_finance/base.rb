# frozen_string_literal: true

module Aionis
  module Integrations
    module OpenFinance
      # Contrato de um provedor de Open Finance (agregador bancário). O app fala
      # só nestes termos; os nomes e formatos do provedor ficam na classe dele.
      #
      # Conexão = um banco ligado pelo cliente (na Pluggy, o "item").
      # Estados de conexão: "active", "updating", "waiting_user", "login_error",
      # "expired", "consent_revoked" e "error" (falha passageira do banco).
      #
      # Falhas trazem data["http_status"]: 0, 408, 429 e 5xx valem nova tentativa.
      class Base < BaseProvider
        # Token para o cliente conectar (ou, com connection_id, reconectar) um banco.
        # @return [Result] data: { "connect_token", "redirect_url", "expires_at" }
        def create_consent(workspace_id:, redirect_url:, connection_id: nil)
          not_implemented!(:create_consent)
        end

        # @return [Result] data: { "external_id", "owner_reference", "status",
        #   "error_code", "institution", "expires_at" }
        def fetch_connection(consent_id:)
          not_implemented!(:fetch_connection)
        end

        # @return [Result] data: { "accounts" => [ { "external_id", "name", "institution",
        #   "bank_code", "branch", "number", "kind", "currency", "balance_cents" } ] }
        def fetch_accounts(consent_id:)
          not_implemented!(:fetch_accounts)
        end

        # Só movimentações já efetivadas, em reais.
        # @return [Result] data: { "transactions" => [ { "external_id", "amount_cents",
        #   "direction", "date", "description", "raw" } ] }
        def fetch_transactions(account_id:, from:, to:)
          not_implemented!(:fetch_transactions)
        end

        # Apaga a conexão no provedor. Já apagada também é sucesso.
        # @return [Result]
        def revoke_consent(consent_id:)
          not_implemented!(:revoke_consent)
        end

        # Identificação opaca do espaço enviada ao provedor, e o caminho de volta.
        def owner_reference(workspace_id) = "aionis-ws-#{workspace_id}"
        def workspace_id_from(reference) = reference.to_s[/\Aaionis-ws-(\d+)\z/, 1]&.to_i

        # A notificação veio mesmo do provedor?
        def valid_webhook?(headers:, raw_body:) = false

        # @return [Hash, nil] { "event_id", "kind", "data" => { "connection_id",
        #   "owner_reference", "account_id", "transaction_ids" } }; kind é um de
        #   "connection_changed", "connection_deleted", "transactions_changed",
        #   "transactions_deleted". nil = evento que não interessa.
        def parse_webhook(payload) = nil

        # Dados do componente do provedor usado no navegador.
        def widget = {}
      end
    end
  end
end
