# A tela que o link do convite abre, com ou sem conta. O token vai na query
# string (?token=) porque ali o log do Rails o esconde; no caminho, não.
class AccountantInvitesController < ApplicationController
  layout "application"

  skip_before_action :authenticate_user!, only: :show
  before_action :set_access
  before_action { response.headers["Cache-Control"] = "private, no-store" }

  def show
    return render :invalid, status: :not_found unless @access&.pending?

    # Depois de entrar ou criar a conta, volta para cá.
    session[:accountant_invite] = params[:token] unless user_signed_in?
  end

  def create
    return render :invalid, status: :not_found unless @access&.pending?

    if @access.accept(current_user)
      redirect_to accountant_workspace_path(@access.workspace_id), notice: "Pronto. Agora você acompanha #{@access.workspace.name}."
    else
      redirect_to accountant_invite_path(token: params[:token]),
                  alert: "Este convite não é para a conta em que você entrou. Saia e entre com o e-mail que recebeu o convite."
    end
  end

  private

  def set_access
    @access = AccountantAccess.find_by_token_for(:invite, params[:token].to_s)
  end
end
