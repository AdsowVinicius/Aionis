require "test_helper"
require_relative "../../../support/billing_helpers"

class Aionis::Billing::CourtesyTest < ActiveSupport::TestCase
  include BillingHelpers

  teardown { Aionis::Integrations.reset! }

  setup do
    user = User.create!(name: "C", email: "c_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @ws = Workspace.create!(name: "Cortesia", kind: "mei", owner: user)
    @plan = Plan.create!(name: "P", slug: "p_#{SecureRandom.hex(3)}", monthly_price_cents: 9900,
                         founder_price_cents: 7900, max_documents_month: 500, max_whatsapp_messages_month: 900)
  end

  test "libera o plano sem cobrança, sem gastar vaga de fundador" do
    vagas = Aionis::Billing.founder_slots_left

    outcome = Aionis::Billing::Courtesy.call(workspace: @ws, plan: @plan, days: 30)

    sub = outcome.subscription
    assert_nil outcome.error
    assert sub.courtesy?
    assert sub.access?
    assert_not sub.access?(31.days.from_now)
    assert_equal 0, sub.price_cents
    assert_equal 0, @ws.billing_payments.count
    assert_equal vagas, Aionis::Billing.founder_slots_left
  end

  test "não passa por cima de quem paga" do
    @ws.create_subscription!(plan: @plan, status: "active", billing_method: "card", mp_preapproval_id: "abc",
                             price_cents: 9900, ends_at: 10.days.from_now)

    outcome = Aionis::Billing::Courtesy.call(workspace: @ws, plan: @plan)

    assert_match "assinatura paga", outcome.error
    assert_equal "card", @ws.reload.subscription.billing_method
  end

  test "cartão autorizado num plano maior não herda o tempo de cortesia" do
    create_plans!
    enable_billing!
    Aionis::Billing::Courtesy.call(workspace: @ws, plan: @cpf)

    checkout!(@ws, @mei, "card")
    checkout = @ws.billing_checkouts.last
    @mp.authorize!(checkout.provider_id)
    Aionis::Billing::Sync.subscription(checkout.provider_id)

    sub = @ws.reload.subscription
    assert_equal @mei, sub.plan
    assert_not sub.access?(1.minute.from_now), "sem pagamento aprovado não há acesso"
  end

  test "cortesia não vira período pago para quem já pagou um dia" do
    sub = @ws.create_subscription!(plan: @plan, status: "canceled", billing_method: "pix", ends_at: 2.months.ago)
    sub.billing_payments.create!(workspace: @ws, plan: @plan, mp_payment_id: "velho", amount_cents: 9900,
                                 status: "approved", paid_at: 3.months.ago)

    outcome = Aionis::Billing::Courtesy.call(workspace: @ws, plan: @plan)

    assert_nil outcome.error
    assert_not outcome.subscription.paid_period?
  end
end
