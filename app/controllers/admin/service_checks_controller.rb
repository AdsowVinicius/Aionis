# Botão "Verificar agora": pergunta ao WhatsApp e à IA se estão respondendo.
class Admin::ServiceChecksController < Admin::BaseController
  def create
    Aionis::ServiceHealth.refresh!
    redirect_to admin_root_path, notice: "Serviços conferidos agora."
  end
end
