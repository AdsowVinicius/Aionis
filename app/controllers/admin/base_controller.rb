# Painel do dono. As rotas já só existem para admin (config/routes.rb); esta
# conferência é a segunda tranca. Quem não é admin recebe o mesmo 404 de uma
# página que não existe.
class Admin::BaseController < ApplicationController
  before_action :require_admin!

  private

  def require_admin!
    raise ActionController::RoutingError, "Not Found" unless current_user&.admin?
  end
end
