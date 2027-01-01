# Cadastro e "Minha conta" sobre o Devise.
#
# Cadastro com freio: criar contas em série é o jeito de gastar o teste grátis
# (e o caixa) várias vezes. O limite é folgado porque operadoras de celular
# dividem o mesmo IP entre muita gente.
class Users::RegistrationsController < Devise::RegistrationsController
  rate_limit to: 5, within: 1.hour, only: :create, store: RATE_LIMIT_STORE,
             with: -> { redirect_to new_user_registration_path, alert: "Muitas tentativas. Tente de novo em uma hora." }

  # Alterar ou excluir a conta pede a senha atual, que o bloqueio do login não
  # protege: sem freio, uma sessão esquecida aberta viraria adivinhação de senha.
  rate_limit to: 10, within: 3.minutes, only: [ :update, :destroy ], store: RATE_LIMIT_STORE, name: "account",
             with: -> { redirect_to edit_user_registration_path, alert: "Muitas tentativas. Aguarde alguns minutos." }

  before_action :load_owned_workspaces, only: [ :edit, :update ]

  # Excluir a conta apaga os dados de vez (LGPD art. 18): exige a senha e só diz
  # que excluiu se excluiu mesmo.
  def destroy
    unless resource.valid_password?(params[:current_password].to_s)
      return redirect_to edit_user_registration_path, alert: "Senha incorreta. Sua conta não foi excluída."
    end

    # Falha quando não dá para cancelar a cobrança no cartão ou desconectar o banco.
    unless resource.destroy
      return redirect_to edit_user_registration_path,
                         alert: "Não foi possível cancelar a cobrança ou desconectar o banco, então sua conta " \
                                "não foi excluída. Tente de novo em alguns minutos."
    end

    Devise.sign_out_all_scopes ? sign_out : sign_out(resource_name)
    set_flash_message! :notice, :destroyed
    redirect_to new_user_session_path, status: :see_other
  end

  protected

  # O aceite é conferido no servidor: campo ausente conta como não aceito.
  def sign_up_params
    super.merge(terms_of_service: params.dig(resource_name, :terms_of_service).to_s)
  end

  def after_update_path_for(_resource) = edit_user_registration_path

  private

  def load_owned_workspaces
    @owned_workspaces = current_user.owned_workspaces.order(:name).to_a
  end
end
