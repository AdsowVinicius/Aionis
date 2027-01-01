module Workspaces
  # Conectar, reconectar e desconectar bancos (Open Finance). Só o dono do
  # espaço. Controller fino: as regras estão em Aionis::OpenFinance.
  class BankConnectionsController < Workspaces::BaseController
    before_action :require_owner!
    before_action :set_consent, only: [:reconnect, :destroy]
    rate_limit to: 20, within: 1.minute, only: [:create, :reconnect, :complete],
               with: -> { render_error("Muitas tentativas. Espere um minuto.", :too_many_requests) }

    CLAIM_ERRORS = {
      not_found:   [ "Conexão não encontrada. Tente conectar de novo.", :not_found ],
      forbidden:   [ "Essa conexão não pertence a este espaço.", :forbidden ],
      unavailable: [ "Conectar bancos não está disponível no seu plano.", :forbidden ],
      limit:       [ "Você já conectou o máximo de bancos deste espaço.", :unprocessable_entity ]
    }.freeze

    def create
      return render_unavailable unless Aionis::OpenFinance::Availability.allowed?(current_workspace)
      unless Aionis::OpenFinance::Availability.slot_free?(current_workspace)
        return render_error(*CLAIM_ERRORS[:limit])
      end

      render_token(service.create)
    end

    def reconnect
      return render_unavailable unless Aionis::OpenFinance::Availability.allowed?(current_workspace)
      return render_error(*CLAIM_ERRORS[:not_found]) unless @consent.connected?

      render_token(service.create(consent: @consent), update_item: @consent.external_id)
    end

    # Chamado pelo navegador quando o componente do banco termina.
    def complete
      outcome = Aionis::OpenFinance::Connection.claim(current_workspace, params[:item_id].to_s)
      return render_error(*CLAIM_ERRORS.fetch(outcome.status)) unless outcome.ok?

      Aionis::OpenFinance::SyncConsentJob.perform_later(outcome.consent.id)
      flash[:notice] = "Banco conectado. As movimentações chegam em alguns minutos."
      render json: { redirect_to: workspace_reconciliations_path(current_workspace) }
    rescue Aionis::OpenFinance::TransientError
      render_error("O banco ainda não respondeu. A conexão aparece aqui em alguns minutos.", :service_unavailable)
    end

    def destroy
      if service.revoke(@consent, reason: "Desconectado pelo cliente")
        redirect_to workspace_reconciliations_path(current_workspace),
                    notice: "Banco desconectado. As movimentações já importadas continuam aqui."
      else
        redirect_to workspace_reconciliations_path(current_workspace),
                    alert: "Não foi possível desconectar agora. Tente de novo em alguns minutos."
      end
    end

    private

    def service = Aionis::OpenFinance::ConsentService.new(current_workspace)

    def set_consent
      @consent = current_workspace.consents.find(params[:id])
    end

    def require_owner!
      return if current_workspace.owner_id == current_user.id

      message = "Só o dono do espaço conecta ou desconecta bancos."
      return render_error(message, :forbidden) if request.format.json?

      redirect_to workspace_reconciliations_path(current_workspace), alert: message
    end

    def render_token(consent, update_item: nil)
      return render_error("O serviço de conexão não respondeu. Tente de novo.", :bad_gateway) unless consent

      render json: { connect_token: consent.connect_token, update_item: update_item }.compact
    end

    def render_unavailable = render_error(*CLAIM_ERRORS[:unavailable])

    def render_error(message, status)
      render json: { error: message }, status: status
    end
  end
end
