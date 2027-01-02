class ApplicationController < ActionController::Base
  include Pundit::Authorization

  allow_browser versions: :modern
  stale_when_importmap_changes

  before_action :authenticate_user!
  before_action :configure_permitted_parameters, if: :devise_controller?
  before_action :set_audit_context
  before_action :remember_chosen_plan, if: :devise_controller?

  layout :choose_layout

  rescue_from Pundit::NotAuthorizedError, with: :handle_unauthorized

  helper_method :current_workspace

  private

  # Plano clicado na página de vendas: segue até o pagamento depois do cadastro.
  def remember_chosen_plan
    return unless request.get? && params[:plan].present?

    session[:chosen_plan] = params[:plan] if Plan.for_sale.exists?(slug: params[:plan].to_s)
  end

  # Disponibiliza o usuário atual para a auditoria (concern Auditable / AuditLog),
  # sem acoplar os models ao controller.
  def set_audit_context
    Current.user = current_user if user_signed_in?
  end

  def choose_layout
    devise_controller? ? "application" : (user_signed_in? ? "authenticated" : "application")
  end

  def current_workspace
    return @current_workspace if defined?(@current_workspace)
    @current_workspace = if params[:workspace_id]
      current_user.workspaces.find_by(id: params[:workspace_id])
    end
  end

  def require_workspace!
    return if current_workspace
    redirect_to workspaces_path, alert: "Workspace não encontrado ou sem permissão de acesso."
  end

  def after_sign_in_path_for(_resource)
    accountant_invite_to_resume || authenticated_root_path
  end

  # Abriu um convite de contador antes de entrar: volta para ele.
  def accountant_invite_to_resume
    token = session.delete(:accountant_invite) or return

    accountant_invite_path(token: token) if AccountantAccess.find_by_token_for(:invite, token)&.pending?
  end

  def after_sign_up_path_for(_resource)
    authenticated_root_path
  end

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:sign_up,         keys: [:name])
    devise_parameter_sanitizer.permit(:account_update,  keys: [:name])
  end

  def handle_unauthorized
    redirect_to root_path, alert: "Você não tem permissão para realizar esta ação."
  end
end
