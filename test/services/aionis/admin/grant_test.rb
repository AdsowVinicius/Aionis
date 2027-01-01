require "test_helper"

class Aionis::Admin::GrantTest < ActiveSupport::TestCase
  setup { @user = User.create!(name: "Dono", email: "dono@t.test", password: "senha1234") }

  test "ninguém nasce admin" do
    assert_not @user.admin?
  end

  test "torna admin pelo e-mail, sem ligar para maiúsculas e espaços" do
    outcome = Aionis::Admin::Grant.call("  Dono@T.test ")

    assert outcome.success?
    assert_equal @user, outcome.user
    assert @user.reload.admin?
    assert_equal "Acesso de dono (admin) concedido", AuditLog.for_auditable(@user).sole.reason
  end

  test "sem e-mail ou sem conta, explica e não muda nada" do
    assert_match(/Informe o e-mail/, Aionis::Admin::Grant.call(nil).error)
    assert_match(/Não há conta/, Aionis::Admin::Grant.call("ninguem@t.test").error)
    assert_not User.where(admin: true).exists?
  end
end
