require "test_helper"

# Login, cadastro e "Minha conta".
class AccountSecurityTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    RATE_LIMIT_STORE.clear
    @user = User.create!(name: "Ana", email: "ana_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
  end

  def log_in(password, user = @user)
    post user_session_path, params: { user: { email: user.email, password: password } }
  end

  def logged_in?
    get workspaces_path
    response.successful?
  end

  def sign_up(extra = {})
    email = "novo_#{SecureRandom.hex(4)}@t.test"
    post user_registration_path, params: { user: { name: "Novo", email: email, password: "senha1234",
                                                   password_confirmation: "senha1234" }.merge(extra) }
    User.find_by(email: email)
  end

  # --- Bloqueio e senha ---

  test "10 senhas erradas bloqueiam a conta por 1 hora" do
    9.times { log_in("errada-123") }
    assert_not @user.reload.access_locked?

    log_in("errada-123")
    assert @user.reload.access_locked?

    RATE_LIMIT_STORE.clear # aqui o teste é o bloqueio da conta, não o limite por IP
    log_in("senha1234")
    assert_not logged_in?, "conta bloqueada não pode entrar, nem com a senha certa"

    travel 61.minutes do
      RATE_LIMIT_STORE.clear
      log_in("senha1234")
      assert logged_in?
      assert_equal 0, @user.reload.failed_attempts
    end
  end

  test "senha nova precisa de 8 caracteres" do
    user = User.new(name: "X", email: "curta@t.test", password: "1234567")

    assert_not user.valid?
    assert user.errors[:password].any?
    user.password = "12345678"
    assert user.valid?
  end

  test "quem já tem senha menor que 8 continua entrando e editando o nome" do
    old = User.new(name: "Antiga", email: "antiga@t.test", password: "abc123")
    old.save!(validate: false)

    log_in("abc123", old)
    assert logged_in?

    put user_registration_path, params: { user: { name: "Antiga Silva", email: old.email, current_password: "abc123" } }
    assert_equal "Antiga Silva", old.reload.name
  end

  # --- Cadastro ---

  test "cadastro mostra a caixa de aceite obrigatória" do
    get new_user_registration_path

    assert_select "input[type=checkbox][name='user[terms_of_service]'][required]"
    assert_select "a[href=?]", terms_path
    assert_select "a[href=?]", privacy_policy_path
  end

  test "sem aceitar os termos não há cadastro, marcada com 0 ou nem enviada" do
    [ {}, { terms_of_service: "0" } ].each do |extra|
      assert_no_difference("User.count") { sign_up(extra) }
      assert_response :unprocessable_content
      assert_match "aceite os Termos de Uso", response.body
    end
  end

  test "cadastro grava quando e qual versão dos termos foi aceita" do
    user = sign_up(terms_of_service: "1")

    assert_in_delta Time.current, user.terms_accepted_at, 1.minute
    assert_equal Aionis::Legal.terms_version, user.terms_version
    assert user.terms_version.present?
  end

  test "data e versão do aceite não vêm do formulário" do
    user = sign_up(terms_of_service: "1", terms_accepted_at: "2000-01-01", terms_version: "inventada")

    assert_equal Aionis::Legal.terms_version, user.terms_version
    assert_operator user.terms_accepted_at, :>, 1.day.ago
  end

  # --- Minha conta ---

  test "tela Minha conta em português, com link no topo" do
    sign_in @user
    get edit_user_registration_path

    assert_response :success
    assert_select "h1", "Minha conta"
    assert_select "h2", "Excluir minha conta"
    assert_no_match(/Cancel my account|leave blank|Update/, response.body)

    get workspaces_path
    assert_select "header a[href=?]", edit_user_registration_path
  end

  test "altera nome, e-mail e senha com a senha atual" do
    sign_in @user
    put user_registration_path, params: { user: { name: "Ana Souza", email: "ana.souza@t.test",
                                                  password: "outrasenha9", password_confirmation: "outrasenha9",
                                                  current_password: "senha1234" } }

    assert_redirected_to edit_user_registration_path
    @user.reload
    assert_equal "Ana Souza", @user.name
    assert_equal "ana.souza@t.test", @user.email
    assert @user.valid_password?("outrasenha9")
  end

  test "sem a senha atual nada muda" do
    sign_in @user
    put user_registration_path, params: { user: { name: "Invasor", email: @user.email, current_password: "errada" } }

    assert_response :unprocessable_content
    assert_equal "Ana", @user.reload.name
  end

  test "excluir a conta pede a senha" do
    sign_in @user

    [ {}, { current_password: "errada" } ].each do |params|
      delete user_registration_path, params: params
      assert_redirected_to edit_user_registration_path
      assert User.exists?(@user.id)
    end
  end

  test "excluir a conta apaga e encerra a sessão" do
    workspace = Workspace.create!(name: "Loja", kind: "mei", owner: @user)
    sign_in @user

    get edit_user_registration_path
    assert_select "a[href=?]", workspace_data_export_path(workspace)

    delete user_registration_path, params: { current_password: "senha1234" }

    assert_redirected_to new_user_session_path
    assert_not User.exists?(@user.id)
    assert_not Workspace.exists?(workspace.id)
    follow_redirect!
    assert_match "foram excluídos", response.body
    assert_not logged_in?
  end
end
