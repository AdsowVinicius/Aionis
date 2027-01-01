module Workspaces
  class DashboardController < Workspaces::BaseController
    # Meses mostrados nos gráficos (?periodo=).
    PERIODS = { "6" => 6, "12" => 12, "36" => 36 }.freeze

    # Sem regra de negócio aqui: o DashboardPresenter compõe toda a inteligência
    # financeira (Aionis::Analytics::Dashboard) com os dados de página.
    def show
      @workspace      = current_workspace
      @months         = PERIODS.fetch(params[:periodo].to_s, 12)
      @dashboard      = DashboardPresenter.new(@workspace, months: @months)
      @alerts_summary = @dashboard.alerts # usado pelo badge da sidebar
    end
  end
end
