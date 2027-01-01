require "test_helper"
require_relative "../../../support/billing_helpers"

# O teste grátis custa dinheiro ao dono: limites, um por número e teto somado.
class Aionis::Billing::TrialLimitsTest < ActiveSupport::TestCase
  include BillingHelpers

  setup do
    create_plans!
    enable_billing!
  end

  teardown { Aionis::Integrations.reset! }

  def workspace_for(user, number: nil)
    Workspace.create!(name: "Loja", kind: "mei", owner: user, whatsapp_number: number).tap do |ws|
      Aionis::Billing::Trial.ensure!(ws)
    end
  end

  def access(workspace) = Aionis::Billing::Access.new(workspace.reload)

  test "o teste é pequeno: 10 documentos e 30 mensagens" do
    ws = workspace_for(create_user!)

    assert_equal 10, access(ws).limit(:documents)
    assert_equal 30, access(ws).limit(:messages)
  end

  test "um número de WhatsApp faz um teste só, mesmo em outra conta" do
    first = workspace_for(create_user!, number: "11988887777")
    TrialPhone.claim!(first)
    assert_not access(first).trial_phone_reused?, "o próprio dono continua usando"

    first.destroy!
    second = workspace_for(create_user!, number: "5511988887777")

    assert access(second).trial_phone_reused?
  end

  test "o hash do número não guarda o número" do
    ws = workspace_for(create_user!, number: "11988887777")
    TrialPhone.claim!(ws)

    assert_no_match(/988887777/, TrialPhone.last.digest)
  end

  test "o teto somado dos testes pausa o assistente do teste, não o de quem paga" do
    config = Aionis::Billing.config
    original = config["trial_budget_messages_month"]
    config["trial_budget_messages_month"] = 2

    spender = workspace_for(create_user!)
    2.times { BillingUsageEvent.record!(spender.id, :messages) }
    newcomer = workspace_for(create_user!)
    payer = workspace_for(create_user!)
    payer.subscription.update!(status: "active", ends_at: 1.month.from_now)

    assert_not access(newcomer).allows?(:messages)
    assert access(newcomer).allows?(:documents), "envio pelo site continua"
    assert access(payer).allows?(:messages)
  ensure
    config["trial_budget_messages_month"] = original
  end
end
