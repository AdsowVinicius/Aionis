require "test_helper"

class AccountantInvitesControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    RATE_LIMIT_STORE.clear
    @owner = user("Dona Ana", "dona-#{SecureRandom.hex(4)}@t.test")
    @workspace = Workspace.create!(name: "Padaria", kind: "empresa", owner: @owner)
    @email = "contador-#{SecureRandom.hex(4)}@t.test"
    @access = @workspace.accountant_accesses.create!(email: @email)
    @token = @access.invite_token
  end

  teardown { RATE_LIMIT_STORE.clear }

  def user(name, email) = User.create!(name: name, email: email, password: "senha1234")

  test "sem conta: abre o convite, cria a conta, aceita e só vê o cliente depois de liberado" do
    get accountant_invite_path(token: @token)
    assert_response :success
    assert_match "Dona Ana", response.body
    assert_no_match @email, response.body, "o link sozinho não conta qual é o e-mail"

    get new_user_registration_path
    assert_match "mesmo e-mail que recebeu o convite", response.body
    post user_registration_path, params: { user: { name: "Contador", email: @email, password: "senha1234",
                                                   password_confirmation: "senha1234", terms_of_service: "1" } }
    assert_redirected_to accountant_invite_path(token: @token)

    post accountant_invite_path, params: { token: @token }
    assert_redirected_to accountant_workspaces_path
    follow_redirect!
    assert_match "Esperando o cliente liberar", response.body
    assert_select "a[href=?]", accountant_workspace_path(@workspace), count: 0
    get accountant_workspace_path(@workspace)
    assert_redirected_to accountant_workspaces_path

    @access.reload.approve!
    get accountant_workspace_path(@workspace)
    assert_response :success
    assert_match "Padaria", response.body

    # Sem espaço próprio, o início dele é a área do contador, não "crie um espaço".
    get authenticated_root_path
    assert_redirected_to accountant_workspaces_path
  end

  test "com conta: entra e volta ao convite" do
    user("Contador", @email)
    get accountant_invite_path(token: @token)
    post user_session_path, params: { user: { email: @email, password: "senha1234" } }

    assert_redirected_to accountant_invite_path(token: @token)
  end

  test "abrir o link não aceita sozinho" do
    sign_in user("Contador", @email)
    get accountant_invite_path(token: @token)

    assert_not @access.reload.accepted?
  end

  test "aceitar sem entrar na conta não funciona" do
    post accountant_invite_path, params: { token: @token }

    assert_redirected_to new_user_session_path
    assert_not @access.reload.accepted?
  end

  test "outra conta com o link não entra" do
    stranger = user("Estranho", "estranho-#{SecureRandom.hex(4)}@t.test")
    sign_in stranger
    post accountant_invite_path, params: { token: @token }

    assert_redirected_to accountant_invite_path(token: @token)
    get accountant_workspace_path(@workspace)
    assert_redirected_to accountant_workspaces_path
  end

  test "link vencido, cancelado, adulterado ou vazio" do
    sign_in user("Contador", @email)
    @access.update_column(:expires_at, 1.minute.ago)
    expired = @access.reload.invite_token
    gone = @workspace.accountant_accesses.create!(email: "x@t.test").tap(&:destroy!).invite_token

    [ expired, gone, @token, "#{@token}x", "", nil ].each do |token|
      get accountant_invite_path(token: token)
      assert_response :not_found
      post accountant_invite_path, params: { token: token }
      assert_response :not_found
    end
    assert_not @access.reload.accepted?
  end

  test "convite que venceu durante o login não prende a pessoa" do
    user("Contador", @email)
    get accountant_invite_path(token: @token)
    @access.destroy!
    post user_session_path, params: { user: { email: @email, password: "senha1234" } }

    assert_redirected_to authenticated_root_path
  end

  test "o token não vai para o log" do
    io = StringIO.new
    original = Rails.logger
    ActionController::Base.logger = ActiveSupport::Logger.new(io)
    get accountant_invite_path(token: @token)

    assert_no_match @token, io.string
    assert_no_match @token, ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters).filter(token: @token).to_s
  ensure
    ActionController::Base.logger = original
  end
end
