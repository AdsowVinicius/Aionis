module Workspaces
  # "Como usar": o tutorial de primeiros passos e o que cada menu faz.
  class GuideController < Workspaces::BaseController
    def show
      current_user.update_columns(guide_seen_at: Time.current) unless current_user.guide_seen_at
    end

    # Fechou o passo a passo: não mostra de novo.
    def seen
      current_user.update_columns(guide_seen_at: Time.current)
      redirect_to params[:start] == "document" ? new_workspace_document_path(current_workspace)
                                               : workspace_dashboard_path(current_workspace)
    end

    def hide_checklist
      current_user.update_columns(first_steps_hidden_at: Time.current)
      redirect_to workspace_dashboard_path(current_workspace)
    end
  end
end
