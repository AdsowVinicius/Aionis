require "test_helper"

class Workspaces::AccountantAccessesControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActionMailer::TestHelper

  setup do
    RATE_LIMIT_STORE.clear
    @smtp = ENV.to_h.slice("SMTP_ADDRESS", "SMTP_USERNAME")
    ENV.delete("SMTP_ADDRESS")
    ENV.delete("SMTP_USERNAME")
    @owner = user("Dono")
    @workspace = Workspace.create!(name: "Loja", kind: "empresa", owner: @owner)
  end

  teardown do
    %w[SMTP_ADDRESS SMTP_USERNAME].each { |key| ENV[key] = @smtp[key] }
    RATE_LIMIT_STORE.clear
  end

  def user(name) = User.create!(name: name, email: "#{SecureRandom.hex(4)}@t.test", password: "senha1234")
  def path = workspace_accountant_accesses_path(@workspace)
  def invite(email) = post(path, params: { accountant_access: { email: email } })

  test "o dono convida, copia o link e cancela" do
    sign_in @owner
    get workspace_settings_path(@workspace)
    assert_select "a[href=?]", path

    assert_no_enqueued_emails { invite("contador@t.test") }
    follow_redirect!
    access = @workspace.accountant_accesses.sole
    assert_select "input[readonly][value=?]", accountant_invite_url(token: access.invite_token)
    assert_match "Copie o link", response.body

    delete workspace_accountant_access_path(@workspace, access)
    assert_redirected_to path
    assert_empty @workspace.accountant_accesses.reload
    assert_equal @owner.id, AuditLog.find_by!(workspace_id: @workspace.id, action: "accountant_revoke").user_id
  end

  test "o dono vê quem aceitou e libera" do
    access = @workspace.accountant_accesses.create!(email: "contador@t.test")
    sign_in @owner
    post approve_workspace_accountant_access_path(@workspace, access)
    assert_not access.reload.approved?, "ninguém aceitou ainda"

    access.accept(User.create!(name: "Contadora Bia", email: "contador@t.test", password: "senha1234"))
    get path
    assert_match "Contadora Bia", response.body
    assert_match "Ele ainda não vê nada", response.body

    post approve_workspace_accountant_access_path(@workspace, access)
    assert_redirected_to path
    assert access.reload.approved?
    assert_equal @owner.id, AuditLog.find_by!(workspace_id: @workspace.id, action: "accountant_approve").user_id
  end

  test "com e-mail configurado, o convite sai por e-mail" do
    ENV["SMTP_ADDRESS"] = "smtp.t.test"
    sign_in @owner

    assert_enqueued_emails(1) { invite("contador@t.test") }
  end

  test "a resposta não diz se o e-mail já tem conta" do
    sign_in @owner
    bodies = [ user("Com conta").email, "sem-conta@t.test" ].map do |email|
      invite(email)
      flash[:notice]
    end

    assert_equal 1, bodies.uniq.size
    get path
    assert_no_match "Com conta", response.body
  end

  test "e-mail ruim volta com o motivo" do
    sign_in @owner
    invite("sem-arroba")

    assert_response :unprocessable_entity
    assert_select "#erro-contador", /E-mail/
  end

  test "renovar vale só para convite não aceito" do
    sign_in @owner
    invite("contador@t.test")
    access = @workspace.accountant_accesses.sole
    access.update!(expires_at: 1.day.ago)

    post renew_workspace_accountant_access_path(@workspace, access)
    assert access.reload.pending?

    access.accept(User.create!(name: "C", email: "contador@t.test", password: "senha1234"))
    assert_no_changes(-> { access.reload.expires_at }) { post renew_workspace_accountant_access_path(@workspace, access) }
  end

  test "membro que não é dono e dono de outro espaço não mexem" do
    access = @workspace.accountant_accesses.create!(email: "contador@t.test")
    access.accept(User.create!(name: "C", email: "contador@t.test", password: "senha1234"))
    member = user("Membro")
    @workspace.workspace_users.create!(user: member, role: "member")
    sign_in member

    get path
    assert_redirected_to workspace_dashboard_path(@workspace)
    assert_no_difference("AccountantAccess.count") do
      invite("x@t.test")
      delete workspace_accountant_access_path(@workspace, access)
      post approve_workspace_accountant_access_path(@workspace, access)
    end

    other = user("Outro")
    theirs = Workspace.create!(name: "Alheia", kind: "mei", owner: other)
    sign_in other
    delete workspace_accountant_access_path(theirs, access)
    assert_response :not_found
    sign_in other # o 404 acima não grava a sessão do teste
    post approve_workspace_accountant_access_path(theirs, access)
    assert_response :not_found
    assert access.reload.waiting?
  end

  test "freio contra convites em série" do
    sign_in @owner
    11.times { invite("sem-arroba") }

    assert_redirected_to path
    assert_match "Muitos convites", flash[:alert]
  end
end
