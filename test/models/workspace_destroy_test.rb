require "test_helper"

class WorkspaceDestroyTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: "D", email: "del_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: @user)

    category     = @workspace.categories.create!(name: "C", kind: "expense")
    @workspace.categories.create!(name: "Sub", kind: "expense", parent: category)
    counterparty = @workspace.counterparties.create!(name: "F", kind: "supplier")
    @workspace.category_rules.create!(name: "R", category: category, counterparty: counterparty)
    @workspace.financial_transactions.create!(kind: "expense", origin: "manual", status: "pending",
                                              description: "Compra", amount_cents: 100,
                                              category: category, counterparty: counterparty)
    AiInteraction.create!(workspace: @workspace, provider: "fake", kind: "classification", prompt: "dado do cliente")
  end

  def assert_nothing_left(id)
    [ Workspace.where(id: id), CategoryRule.where(workspace_id: id), Category.where(workspace_id: id),
      Counterparty.where(workspace_id: id), FinancialTransaction.where(workspace_id: id),
      AuditLog.where(workspace_id: id), AiInteraction.where(workspace_id: id) ].each do |relation|
      assert_not relation.exists?, "sobrou registro em #{relation.klass.name}"
    end
    assert_not AiInteraction.where(prompt: "dado do cliente").exists?
  end

  test "exclui o workspace com regra, sem deixar dados nem auditoria" do
    assert AuditLog.where(workspace_id: @workspace.id).exists?

    @workspace.destroy!

    assert_nothing_left(@workspace.id)
  end

  test "excluir a conta leva os workspaces junto" do
    @user.destroy!

    assert_nothing_left(@workspace.id)
  end
end
