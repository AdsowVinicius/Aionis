module Workspaces
  # Painel (somente leitura) do WhatsApp. O número é único/global do Aionis e é
  # configurado por ENV (não por workspace). Aqui a pessoa apenas vê o status e
  # registra o próprio número de WhatsApp (Workspace#whatsapp_number, salvo via
  # WorkspacesController#update) para ser reconhecida nas mensagens.
  class WhatsappChannelsController < Workspaces::BaseController
    def index
      @channels          = current_workspace.workspace_channels.order(created_at: :desc)
      @provider_key      = Aionis::Integrations.active_provider_key(:whatsapp)
      @provider_ready    = Aionis::Integrations.configured?(:whatsapp) && ServiceCheck.live?(:whatsapp)
      @last_incoming_at  = current_workspace.incoming_messages.maximum(:received_at)
      @aionis_number     = aionis_number
    end

    def verification_code
      current_workspace.issue_whatsapp_code!
      redirect_to workspace_whatsapp_channels_path(current_workspace)
    end

    private

    # Número global do Aionis (o mesmo publicado na Política de Privacidade).
    def aionis_number
      YAML.load_file(Rails.root.join("config", "aionis", "legal.yml"))["whatsapp_number"].presence
    end
  end
end
