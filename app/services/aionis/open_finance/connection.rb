# frozen_string_literal: true

module Aionis
  module OpenFinance
    # Conexão de um banco no provedor: confirmar que é deste espaço (claim) e
    # trazer o estado atual (refresh). Nunca confia no que vem do navegador ou da
    # notificação: pergunta ao provedor.
    class Connection
      # orphan: conexão nova, criada no provedor, que não vamos aceitar.
      Outcome = Struct.new(:status, :consent, :orphan, keyword_init: true) do
        def ok? = status == :ok
      end

      class << self
        # status: :ok, :not_found, :forbidden, :unavailable (plano) ou :limit.
        def claim(workspace, connection_id)
          result = fetch(connection_id)
          return Outcome.new(status: :not_found) unless result.success?

          data = result.data
          unless data["owner_reference"] == provider.owner_reference(workspace.id)
            return Outcome.new(status: :forbidden)
          end

          outcome = workspace.with_lock { bind(workspace, connection_id) }
          if outcome.ok?
            apply(outcome.consent, data)
          elsif outcome.orphan
            # Não pode ficar cobrando por uma conexão que o plano não cobre.
            TransientError.check!(provider.revoke_consent(consent_id: connection_id))
          end
          outcome
        end

        def refresh(consent)
          result = fetch(consent.external_id)
          apply(consent, result.data) if result.success?
          consent
        end

        private

        def provider = Aionis::Integrations.open_finance

        def fetch(connection_id)
          TransientError.check!(provider.fetch_connection(consent_id: connection_id))
        end

        def bind(workspace, connection_id)
          existing = Consent.find_by(provider: provider.provider_key, external_id: connection_id)
          if existing
            return Outcome.new(status: :forbidden) if existing.workspace_id != workspace.id
            return Outcome.new(status: :not_found) if existing.revoked?
            return Outcome.new(status: :unavailable) unless Availability.allowed?(workspace)

            return Outcome.new(status: :ok, consent: existing)
          end

          return Outcome.new(status: :unavailable, orphan: true) unless Availability.allowed?(workspace)
          return Outcome.new(status: :limit, orphan: true) unless Availability.slot_free?(workspace)

          consent = workspace.consents.pending.where(external_id: nil, provider: provider.provider_key).order(:id).last ||
                    workspace.consents.create!(provider: provider.provider_key, status: "pending")
          ConsentService.new(workspace).activate(consent, external_id: connection_id)
          Outcome.new(status: :ok, consent: consent)
        end

        def apply(consent, data)
          previous = consent.status
          status = data["status"].to_s
          # Atualizando ou banco fora do ar: o acesso foi aceito (a Pluggy não
          # atualiza sozinha uma conexão com login recusado).
          status = "active" if %w[updating error].include?(status)
          status = previous unless Consent.statuses.key?(status)

          metadata = consent.metadata.merge(
            "institution" => data["institution"].presence || consent.metadata["institution"],
            "error_code"  => data["error_code"]
          ).compact
          expires_at = data["expires_at"].present? ? Time.zone.parse(data["expires_at"].to_s) : consent.expires_at
          consent.update!(status: status, metadata: metadata, expires_at: expires_at)

          return if previous == status

          AuditLog.log(action: "integration", origin: "integration", workspace: consent.workspace,
                       provider: consent.provider, reason: "Estado da conexão bancária mudou",
                       metadata: { consent_id: consent.id, from: previous, to: status,
                                   error_code: data["error_code"] })
        end
      end
    end
  end
end
