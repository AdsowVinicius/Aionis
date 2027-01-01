module Workspaces
  # "Baixar meus dados". Controller fino: o conteúdo é montado em
  # Aionis::Exports::WorkspaceData. Só o dono baixa o pacote completo.
  class DataExportsController < Workspaces::BaseController
    def show
      unless current_workspace.owner_id == current_user.id
        return redirect_to workspace_settings_path(current_workspace),
                           alert: "Só o dono do espaço pode baixar todos os dados."
      end

      data = Aionis::Exports::WorkspaceData.call(current_workspace)
      AuditLog.log(action: "export", origin: "user", workspace: current_workspace, user: current_user,
                   reason: "Dados do espaço baixados")

      response.headers["Cache-Control"] = "private, no-store"
      send_data JSON.pretty_generate(data), type: "application/json; charset=utf-8",
                filename: "aionis-meus-dados-#{current_workspace.id}-#{Date.current}.json"
    end
  end
end
