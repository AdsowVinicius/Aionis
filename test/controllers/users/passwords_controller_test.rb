require "test_helper"
require_relative "../../support/env_helpers"

class Users::PasswordsControllerTest < ActionDispatch::IntegrationTest
  include EnvHelpers

  # Servidor de e-mail que não atende.
  class Unreachable
    attr_accessor :settings

    def initialize(settings) = @settings = settings
    def deliver!(_mail) = raise(Errno::ECONNREFUSED)
  end

  setup do
    RATE_LIMIT_STORE.clear
    ActionMailer::Base.deliveries.clear
    @user = User.create!(name: "Ana", email: "ana@t.test", password: "senha1234")
  end

  def ask_reset = post(user_password_path, params: { user: { email: @user.email } })

  test "sem SMTP a tela diz que o envio está em ativação e mostra o suporte" do
    get new_user_password_path

    assert_response :success
    assert_includes response.body, "O envio de e-mail está em ativação"
    assert_select "a[href=?]", "mailto:#{Aionis::Support.email}"
    assert_select "a[href=?]", Aionis::Support.whatsapp_url
    assert_select "form[action=?]", user_password_path, count: 0
  end

  test "sem SMTP o pedido não finge que enviou nem cria link" do
    ask_reset

    assert_redirected_to new_user_password_path
    follow_redirect!
    assert_includes response.body, "Nada foi enviado"
    assert_empty ActionMailer::Base.deliveries
    assert_nil @user.reload.reset_password_token
  end

  test "com SMTP manda o link em português pelo remetente configurado" do
    ENV["SMTP_ADDRESS"] = "smtp.t.test"
    ENV["SMTP_FROM"] = "contato@loja.test"

    get new_user_password_path
    assert_select "form[action=?]", user_password_path
    ask_reset

    assert_redirected_to new_user_session_path
    mail = ActionMailer::Base.deliveries.sole
    assert_equal [ "contato@loja.test" ], mail.from
    assert_equal [ @user.email ], mail.to
    assert_equal "Instruções de redefinição de senha", mail.subject
    assert_includes mail.body.decoded, "Criar senha nova"
    follow_redirect!
    assert_includes response.body, "instruções sobre como redefinir sua senha"
  end

  test "servidor de e-mail fora do ar vira aviso, não erro nem promessa" do
    ENV["SMTP_ADDRESS"] = "smtp.t.test"
    original = ActionMailer::Base.delivery_method
    ActionMailer::Base.add_delivery_method :unreachable, Unreachable
    ActionMailer::Base.delivery_method = :unreachable

    ask_reset

    assert_redirected_to new_user_password_path
    follow_redirect!
    assert_includes response.body, "Não foi possível enviar o e-mail agora"
  ensure
    ActionMailer::Base.delivery_method = original if original
  end

  test "limita os pedidos por IP" do
    ENV["SMTP_ADDRESS"] = "smtp.t.test"

    6.times { ask_reset }

    assert_redirected_to new_user_password_path
    assert_equal 5, ActionMailer::Base.deliveries.size
  end

  test "login em português, inclusive o erro de senha" do
    get new_user_session_path
    assert_select "h1", "Entrar na sua conta"
    assert_select "a[href=?]", new_user_password_path, "Esqueci minha senha"

    post user_session_path, params: { user: { email: @user.email, password: "errada123" } }
    assert_includes response.body, "E-mail ou senha inválidos"
  end
end
