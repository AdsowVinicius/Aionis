module Accountant
  # Área do contador: só leitura, só os espaços que o aceitaram. Nenhuma ação
  # daqui muda dados do cliente, e nada daqui consome o plano dele.
  class BaseController < ApplicationController
    include Pagy::Backend

    layout "accountant"

    before_action :set_access
    before_action { response.headers["Cache-Control"] = "private, no-store" }

    helper_method :month, :whole_period?

    private

    # Conferido a cada pedido: tirou o acesso, a próxima página já não abre.
    def set_access
      @access = current_user.accountant_accesses.active.includes(:workspace).find_by(workspace_id: workspace_param)
      return redirect_to(accountant_workspaces_path, alert: "Espaço não encontrado ou sem permissão.") unless @access

      @workspace = Current.workspace = @access.workspace
      @access.seen!
    end

    def workspace_param = params[:workspace_id]

    # Mês escolhido (?mes=2027-01); qualquer outra coisa vira o mês atual.
    def month
      @month ||= begin
        match = params[:mes].to_s.match(/\A(20\d{2})-(0[1-9]|1[0-2])\z/)
        match ? Date.new(match[1].to_i, match[2].to_i, 1) : Date.current.beginning_of_month
      end
    end

    def whole_period? = params[:mes] == "tudo"
  end
end
