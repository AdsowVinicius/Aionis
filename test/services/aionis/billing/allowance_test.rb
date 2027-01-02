require "test_helper"
require_relative "../../../support/billing_helpers"

# Espaços incluídos no plano: dividem os limites e nunca passam da quantidade.
class Aionis::Billing::AllowanceTest < ActiveSupport::TestCase
  include BillingHelpers

  setup do
    create_plans!
    enable_billing!
    @owner = create_user!
  end

  teardown { Aionis::Integrations.reset! }

  def space!(kind: "mei", owner: @owner)
    Workspace.create!(name: "E#{SecureRandom.hex(3)}", kind: kind, owner: owner)
             .tap { |ws| Aionis::Billing::Trial.ensure!(ws) }.reload
  end

  def pay!(workspace, slug)
    workspace.subscription.update!(plan: Plan.find_by!(slug: slug), status: "active", billing_method: "pix",
                                   ends_at: 1.month.from_now)
  end

  def access(workspace) = Aionis::Billing::Access.new(Workspace.find(workspace.id))
  def allowance = Aionis::Billing::Allowance.new(User.find(@owner.id))

  test "cada plano diz quantos espaços inclui" do
    assert_equal({ "cpf" => 1, "cpf_plus" => 2, "mei" => 2, "mei_plus" => 3,
                   "empresa" => 3, "empresa_plus" => 5, "gestao" => 10 },
                 Plan.pluck(:slug, :max_workspaces).to_h)
  end

  test "o segundo espaço entra no plano e divide o mesmo limite" do
    first = space!
    pay!(first, "mei")
    second = space!(kind: "cpf")

    assert_equal first, access(second).included_in
    assert access(second).allows?(:documents)

    BillingUsageEvent.record!(second.id, :documents)
    assert_equal 1, access(first).used(:documents)
    assert_equal 1, access(second).used(:documents)

    (Plan.find_by!(slug: "mei").max_documents_month - 1).times { BillingUsageEvent.record!(first.id, :documents) }
    assert_not access(first).allows?(:documents)
    assert_not access(second).allows?(:documents)
  end

  test "não há vaga além do que o plano inclui" do
    first = space!
    pay!(first, "mei")
    assert allowance.room?

    second = space!
    assert_not allowance.room?

    # Espaço que já existia além do limite continua, só que sem leitura nem IA.
    third = space!
    assert_equal first, access(second).included_in
    assert_nil access(third).included_in
    assert_not access(third).allows?(:documents)
  end

  test "plano pequeno não inclui espaço de perfil maior" do
    first = space!(kind: "cpf")
    pay!(first, "cpf_plus")
    company = space!(kind: "empresa")

    assert_nil access(company).included_in
    assert_not access(company).allows?(:messages)
  end

  test "no teste grátis o segundo espaço divide o teste" do
    first = space!
    second = space!

    assert_equal first, access(second).included_in
    BillingUsageEvent.record!(second.id, :messages)
    assert_equal 1, access(first).used(:messages)
    assert_equal 1, Aionis::Billing::Access.trial_usage_this_month.count
  end

  test "sem plano ativo só cabe um espaço" do
    first = space!
    first.subscription.update!(status: "expired")

    assert_equal 1, allowance.limit
    assert_not allowance.room?
  end

  test "apagar o espaço incluído não devolve o limite gasto" do
    first = space!
    pay!(first, "mei")
    second = space!
    BillingUsageEvent.record!(second.id, :documents)

    second.destroy!

    assert_equal 1, access(first).used(:documents)
  end

  test "trocar o perfil do espaço incluído não devolve o limite gasto" do
    first = space!
    pay!(first, "mei")
    second = space!(kind: "cpf")
    BillingUsageEvent.record!(second.id, :documents)

    second.update!(kind: "empresa")

    assert_nil access(second).included_in
    assert_equal 1, access(first).used(:documents)
  end

  test "dar plano próprio ao espaço incluído não devolve o limite do principal" do
    first = space!
    pay!(first, "mei")
    second = space!(kind: "cpf")
    BillingUsageEvent.record!(second.id, :documents)

    pay!(second, "cpf")

    assert_equal 1, access(first).used(:documents)
    assert_equal 0, access(second).used(:documents)
  end

  test "excluir a conta apaga os espaços sem erro" do
    first = space!
    pay!(first, "empresa")
    BillingUsageEvent.record!(space!.id, :documents)

    assert_difference -> { Workspace.count }, -2 do
      User.find(@owner.id).destroy!
    end
  end
end
