require "test_helper"

class AccountantAccessTest < ActiveSupport::TestCase
  setup do
    @owner = user("Dono")
    @workspace = Workspace.create!(name: "Loja", kind: "empresa", owner: @owner)
    @accountant = user("Contadora")
  end

  def user(name) = User.create!(name: name, email: "#{SecureRandom.hex(4)}@t.test", password: "senha1234")
  def invite(email = @accountant.email) = @workspace.accountant_accesses.create!(email: email)
  def find(token) = AccountantAccess.find_by_token_for(:invite, token)

  test "convite normaliza o e-mail, vence em 7 dias e fica na auditoria" do
    access = invite("  Contador@Escritorio.COM ")

    assert_equal "contador@escritorio.com", access.email
    assert_in_delta 7.days.from_now, access.expires_at, 5
    assert access.pending?
    assert AuditLog.exists?(workspace_id: @workspace.id, action: "accountant_invite")
  end

  test "recusa e-mail inválido, repetido e de quem já é do espaço" do
    invite("a@t.test")

    [ "", "sem-arroba", "A@t.test", @owner.email ].each do |email|
      assert_not AccountantAccess.new(workspace: @workspace, email: email).valid?, email
    end
  end

  test "cada espaço tem um limite de contadores" do
    AccountantAccess::LIMIT.times { |i| invite("c#{i}@t.test") }

    assert_not AccountantAccess.new(workspace: @workspace, email: "mais@t.test").valid?
  end

  test "só a conta com o e-mail convidado aceita, e uma vez só" do
    access = invite
    token = access.invite_token

    assert_not access.accept(user("Outra"))
    assert_not AccountantAccess.active.exists?(access.id)

    assert access.accept(@accountant)
    assert_equal @accountant, access.reload.user
    assert_not access.accept(@accountant)
    assert_nil find(token), "o link morre depois do aceite"
    assert AuditLog.exists?(workspace_id: @workspace.id, action: "accountant_accept", user_id: @accountant.id)
  end

  test "aceitar não libera: o e-mail da conta não é verificado, então quem decide é o dono" do
    access = invite
    assert_not access.approve!, "não dá para liberar antes do aceite"

    access.accept(@accountant)
    assert access.waiting?
    assert_not_includes AccountantAccess.active, access

    assert access.approve!
    assert access.approved?
    assert_includes AccountantAccess.active, access
    assert_not access.approve!
    assert_equal 1, AuditLog.where(workspace_id: @workspace.id, action: "accountant_approve").count
  end

  test "convite vencido não entra, e renovar mata o link antigo" do
    access = invite
    old = access.invite_token
    access.update!(expires_at: 1.minute.ago)
    assert_not access.accept(@accountant)

    access.renew!

    assert_nil find(old)
    assert_equal access, find(access.invite_token)
    assert access.accept(@accountant)
  end

  test "o link não carrega o e-mail convidado" do
    payload = Base64.urlsafe_decode64(invite.invite_token.split("--").first)

    assert_match "AccountantAccess", payload, "o que vai no link é legível"
    assert_no_match @accountant.email, payload
  end

  test "não dá acesso completo ao espaço" do
    access = invite
    access.accept(@accountant)

    assert_empty @accountant.workspaces
    assert_not_includes @workspace.users, @accountant
  end

  test "excluir o espaço ou a conta do contador leva o acesso junto" do
    invite.accept(@accountant)
    @accountant.destroy!
    assert_empty @workspace.accountant_accesses.reload
    assert AuditLog.exists?(workspace_id: @workspace.id, action: "accountant_revoke")

    invite("outro@t.test")
    assert_difference("AccountantAccess.count", -1) { @workspace.destroy! }
  end
end
