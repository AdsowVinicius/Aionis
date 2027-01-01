# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Consentimento Open Finance: criação, ativação e revogação.
    # Toda comunicação passa por Aionis::Integrations.open_finance (o app não
    # conhece Pluggy/Belvo/Quanto). Registra AuditLog em cada passo.
    class ConsentService
      def self.create(workspace, redirect_url: nil) = new(workspace).create(redirect_url: redirect_url)

      def initialize(workspace)
        @workspace = workspace
      end

      # Inicia o consentimento (o componente do provedor cria a conexão).
      # Com `consent`, é uma reconexão do mesmo banco.
      def create(redirect_url: nil, consent: nil)
        options = { workspace_id: @workspace.id, redirect_url: redirect_url }
        options[:connection_id] = consent.external_id if consent
        result = provider.create_consent(**options)
        return nil unless result.success?

        reason = consent ? "Reconexão iniciada" : "Consentimento iniciado"
        # Tentativas abandonadas não se acumulam.
        consent ||= @workspace.consents.pending.where(external_id: nil, provider: provider_key).order(:id).last ||
                    @workspace.consents.new(provider: provider_key, status: "pending")
        consent.update!(connect_token: result.data["connect_token"], redirect_url: result.data["redirect_url"])
        audit(consent, reason)
        consent
      end

      # Ativa o consentimento com a conexão criada no provedor.
      def activate(consent, external_id:)
        consent.update!(external_id: external_id, status: "active", connect_token: nil, redirect_url: nil)
        audit(consent, "Consentimento ativado")
        consent
      end

      # false = o provedor não confirmou; nada muda e dá para tentar de novo.
      def revoke(consent, reason: "Consentimento revogado")
        if consent.external_id.present?
          result = provider.revoke_consent(consent_id: consent.external_id)
          return false unless result.success? || result.unavailable?
        end
        mark_revoked(consent, reason)
      end

      # Já apagada no provedor: só registra aqui.
      def mark_revoked(consent, reason)
        return consent if consent.revoked?

        consent.update!(status: "revoked", revoked_at: Time.current, connect_token: nil, redirect_url: nil)
        audit(consent, reason)
        consent
      end

      private

      def provider     = Aionis::Integrations.open_finance
      def provider_key = provider.try(:provider_key) || "pluggy"

      def audit(consent, reason)
        AuditLog.log(
          action: "integration", origin: Current.user ? "user" : "integration",
          workspace: @workspace, user: Current.user, provider: consent.provider, reason: reason,
          metadata: { consent_id: consent.id, external_id: consent.external_id, status: consent.status }
        )
      end
    end
  end
end
