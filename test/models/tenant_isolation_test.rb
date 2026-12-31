require "test_helper"

class TenantIsolationTest < ActiveSupport::TestCase
  setup do
    user = User.create!(name: "T", email: "iso_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @mine   = Workspace.create!(name: "A", kind: "empresa", owner: user)
    @theirs = Workspace.create!(name: "B", kind: "empresa", owner: user)
  end

  test "regra não aceita fornecedor nem categoria de outro workspace" do
    counterparty = @theirs.counterparties.create!(name: "Fornecedor alheio", kind: "supplier")
    category     = @theirs.categories.create!(name: "Alheia", kind: "expense")

    rule = @mine.category_rules.build(name: "R", keywords: "x", counterparty: counterparty, category: category)

    assert_not rule.valid?
    assert rule.errors[:counterparty].any?
    assert rule.errors[:category].any?
  end

  test "regra global não pode apontar para dados de um cliente" do
    counterparty = @theirs.counterparties.create!(name: "F", kind: "supplier")

    assert_not CategoryRule.new(name: "G", origin: "seed", counterparty: counterparty).valid?
  end

  test "categoria não pode ser filha de categoria de outro workspace" do
    parent = @theirs.categories.create!(name: "Pai alheio", kind: "expense")

    child = @mine.categories.build(name: "Filha", kind: "expense", parent: parent)

    assert_not child.valid?
    assert child.errors[:parent].any?
  end
end
