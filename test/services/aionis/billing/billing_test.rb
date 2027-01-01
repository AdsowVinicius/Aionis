require "test_helper"
require_relative "../../../support/billing_helpers"

class Aionis::BillingTest < ActiveSupport::TestCase
  include BillingHelpers

  setup do
    create_plans!
    enable_billing!
    @user = create_user!
    # Perfil CPF: pode comprar o dele e os maiores, então dá para subir e descer.
    @workspace = Workspace.create!(name: "Loja", kind: "cpf", owner: @user)
  end

  teardown { Aionis::Integrations.reset! }

  def subscription = @workspace.reload.subscription
  def access = Aionis::Billing::Access.new(@workspace.reload)

  # Compra no cartão até a primeira cobrança.
  def subscribe_card!(plan = @mei, payment_id: "100")
    outcome = checkout!(@workspace, plan, "card")
    checkout = @workspace.billing_checkouts.order(:id).last
    @mp.authorize!(checkout.provider_id)
    Aionis::Billing::Sync.subscription(checkout.provider_id)
    [ outcome, checkout ]
  end

  def pay_pix!(plan, payment_id:)
    checkout!(@workspace, plan, "pix")
    checkout = @workspace.billing_checkouts.order(:id).last
    @mp.pay!(checkout.reference, payment_id: payment_id, amount: checkout.amount_cents / 100.0)
    Aionis::Billing::Sync.payment(payment_id)
    checkout
  end

  test "teste grátis é um por pessoa, com os limites do teste" do
    assert access.allows?(:documents)
    assert subscription.trial?
    assert_equal 10, access.limit(:documents)
    assert_equal 30, access.limit(:messages)

    outro = Workspace.create!(name: "Casa", kind: "cpf", owner: @user)
    refute Aionis::Billing::Access.new(outro).allows?(:documents)
    assert_equal "expired", outro.reload.subscription.status
  end

  test "sem meio de pagamento configurado nada é bloqueado" do
    Aionis::Integrations.reset!
    assert access.allows?(:documents)
    assert_nil subscription
  end

  test "depois de 14 dias o teste para a leitura automática" do
    assert access.allows?(:messages)
    travel 15.days do
      refute access.allows?(:messages)
      refute access.allows?(:documents)
    end
  end

  test "limite do teste conta os documentos enviados" do
    assert access.allows?(:documents)
    10.times { @workspace.documents.new(source: "web", status: "pending").save!(validate: false) }
    refute access.allows?(:documents)
    assert access.allows?(:documents, counted: true)
  end

  test "cartão: compra no teste cobra só depois dele, com preço de fundador" do
    outcome, checkout = subscribe_card!

    assert_match "https://mp.test/", outcome.url
    assert_equal 4990, checkout.amount_cents
    sent = @mp.subscriptions.fetch(checkout.provider_id)
    assert_equal 49.9, sent.dig("auto_recurring", "transaction_amount")
    trial_end = subscription.trial_ends_at
    assert_in_delta trial_end, Time.zone.parse(sent.dig("auto_recurring", "start_date")), 1
    assert subscription.active?
    assert_in_delta trial_end, subscription.ends_at, 1
    assert_nil subscription.founder_until # a vaga só é gasta quando o dinheiro entra
    assert_empty @workspace.billing_payments
  end

  test "cobrança mensal estende um mês e notificação repetida não estende de novo" do
    _, checkout = subscribe_card!
    due = subscription.ends_at
    @mp.charge!(checkout.provider_id, payment_id: "555", amount: 49.9, at: due)

    3.times { Aionis::Billing::Sync.authorized_payment("555") }
    Aionis::Billing::Sync.subscription(checkout.provider_id)

    assert_equal 1, @workspace.billing_payments.count
    assert_in_delta due + 1.month, subscription.ends_at, 1
    assert_in_delta due + 12.months, subscription.founder_until, 1
    assert_equal 150, access.limit(:documents)
  end

  test "recusa na renovação dá 3 dias de folga a quem já pagava" do
    _, checkout = subscribe_card!
    first = subscription.ends_at
    @mp.charge!(checkout.provider_id, payment_id: "8", amount: 49.9, at: first)
    Aionis::Billing::Sync.authorized_payment("8")
    due = subscription.ends_at
    @mp.charge!(checkout.provider_id, payment_id: "9", amount: 49.9, status: "rejected", at: due)
    Aionis::Billing::Sync.authorized_payment("9")

    assert subscription.past_due?
    travel_to(due + 2.days) { assert access.active? }
    travel_to(due + 4.days) { refute access.active? }
  end

  test "pix: um mês por pagamento, sem renovar sozinho" do
    checkout = pay_pix!(@mei, payment_id: "201")

    assert checkout.reload.approved?
    assert subscription.active?
    assert_equal "pix", subscription.billing_method
    trial_end = subscription.trial_ends_at
    assert_in_delta trial_end + 1.month, subscription.ends_at, 1

    Aionis::Billing::Sync.payment("201")
    assert_equal 1, @workspace.billing_payments.count
    travel_to(trial_end + 1.month + 4.days) { refute access.active? }
  end

  test "pagamento menor que o preço ou pendente não libera nada" do
    checkout!(@workspace, @mei, "pix")
    checkout = @workspace.billing_checkouts.last

    @mp.pay!(checkout.reference, payment_id: "1", amount: 1.0)
    @mp.pay!(checkout.reference, payment_id: "2", amount: 49.9, status: "pending")
    Aionis::Billing::Sync.payment("1")
    Aionis::Billing::Sync.payment("2")

    assert subscription.trial?
    assert_empty @workspace.billing_payments
  end

  test "pagamento que só aparece na busca é confirmado pela conferência" do
    checkout!(@workspace, @mei, "pix")
    checkout = @workspace.billing_checkouts.last
    @mp.pay!(checkout.reference, payment_id: "31", amount: 49.9)

    Aionis::Billing::Sync.all

    assert subscription.active?
  end

  test "subir de plano converte o tempo já pago na proporção dos preços" do
    travel 20.days
    pay_pix!(@cpf, payment_id: "301")
    paid_until = subscription.ends_at
    remaining = paid_until - Time.current

    pay_pix!(@mei, payment_id: "302")

    expected = Time.current + remaining * (2490.0 / 5990) + 1.month
    assert_equal "mei", subscription.plan.slug
    assert_in_delta expected, subscription.ends_at, 60
  end

  test "descer de plano só vale quando o período pago terminar" do
    travel 20.days
    pay_pix!(@mei, payment_id: "401")
    mei_until = subscription.ends_at

    pay_pix!(@cpf, payment_id: "402")

    assert_equal "mei", subscription.effective_plan.slug
    assert_in_delta mei_until, subscription.next_plan_at, 1
    assert_in_delta mei_until + 1.month, subscription.ends_at, 1
    travel_to(mei_until + 1.day) { assert_equal "cpf", subscription.effective_plan.slug }
  end

  # Paga um mês de MEI e agenda o CPF para depois dele.
  def mei_then_cpf_by_pix!
    Aionis::Billing::Trial.ensure!(@workspace) # teste já vencido na hora da compra
    travel 20.days
    pay_pix!(@mei, payment_id: "901")
    mei_until = subscription.ends_at
    pay_pix!(@cpf, payment_id: "902")
    mei_until
  end

  test "cancelar não transforma o mês pago como CPF em mês de MEI" do
    mei_until = mei_then_cpf_by_pix!

    assert Aionis::Billing::Cancellation.call(subscription)

    travel_to(mei_until + 1.day) do
      assert access.active?
      assert_equal "cpf", subscription.effective_plan.slug
    end
  end

  test "comprar o CPF de novo no cartão não adia o fim do MEI" do
    mei_until = mei_then_cpf_by_pix!

    subscribe_card!(@cpf)
    assert_in_delta mei_until, subscription.next_plan_at, 1

    checkout!(@workspace, @cpf, "card")
    assert_in_delta mei_until, subscription.next_plan_at, 1
  end

  test "devolver o mês de MEI passa para o plano menor na hora" do
    mei_then_cpf_by_pix!
    mei_checkout = @workspace.billing_checkouts.find_by!(plan: @mei)
    @mp.pay!(mei_checkout.reference, payment_id: "901", amount: 49.9, status: "refunded")

    Aionis::Billing::Sync.payment("901")

    assert_equal "cpf", subscription.effective_plan.slug
  end

  test "trocar o plano no cartão muda só o valor quando é para baixo" do
    _, checkout = subscribe_card!

    outcome = checkout!(@workspace, @cpf, "card")

    assert_nil outcome.url
    assert_match "Plano alterado", outcome.notice
    assert_equal "cpf", subscription.plan.slug
    assert_equal [ checkout.provider_id, 19.9 ], [ @mp.updated.last.first, @mp.updated.last.last.dig("auto_recurring", "transaction_amount") ]
  end

  test "subir no cartão cria nova assinatura e cancela a antiga" do
    _, old = subscribe_card!(@cpf)

    _, new_checkout = subscribe_card!(@mei)

    assert_equal "mei", subscription.plan.slug
    assert_equal new_checkout.provider_id, subscription.mp_preapproval_id
    assert_includes @mp.updated, [ old.provider_id, { "status" => "cancelled" } ]
  end

  test "cancelar para a cobrança e mantém o acesso até o fim do período" do
    _, checkout = subscribe_card!
    due = subscription.ends_at

    assert Aionis::Billing::Cancellation.call(subscription)

    assert subscription.canceled?
    assert_includes @mp.updated, [ checkout.provider_id, { "status" => "cancelled" } ]
    travel_to(due - 1.hour) { assert access.active? }
    travel_to(due + 1.hour) { refute access.active? }
  end

  test "se o Mercado Pago não responder, o cancelamento não é dado como feito" do
    subscribe_card!
    @mp.down = true

    refute Aionis::Billing::Cancellation.call(subscription)
    assert subscription.active?
  end

  test "devolução encerra a assinatura" do
    Aionis::Billing::Trial.ensure!(@workspace)
    travel 20.days
    checkout = pay_pix!(@mei, payment_id: "501")
    @mp.pay!(checkout.reference, payment_id: "501", amount: 49.9, status: "refunded")

    Aionis::Billing::Sync.payment("501")

    assert subscription.canceled?
    refute access.active?
    assert @workspace.billing_payments.first.refunded?
  end

  test "preço de fundador acaba depois de 12 meses no cartão" do
    _, checkout = subscribe_card!
    @mp.charge!(checkout.provider_id, payment_id: "70", amount: 49.9, at: subscription.ends_at)
    Aionis::Billing::Sync.authorized_payment("70")
    sub = subscription
    sub.update!(ends_at: sub.founder_until)

    Aionis::Billing::Sync.all

    assert_equal 5990, subscription.price_cents
    assert_equal 59.9, @mp.subscriptions.dig(checkout.provider_id, "auto_recurring", "transaction_amount")
  end

  test "sem vagas de fundador vale o preço cheio" do
    assert_equal 4990, Aionis::Billing.price_for(nil, @mei)

    slots = Aionis::Billing.config["founder_slots"]
    begin
      Aionis::Billing.config["founder_slots"] = 0
      assert_equal 5990, Aionis::Billing.price_for(nil, @mei)
    ensure
      Aionis::Billing.config["founder_slots"] = slots
    end
  end

  test "Gestão não é vendido pela internet" do
    outcome = checkout!(@workspace, Plan.find_by!(slug: "gestao"), "card")

    assert_equal "Este plano não está à venda.", outcome.error
  end

  test "apagar o workspace não esbarra na cobrança" do
    travel 20.days
    pay_pix!(@mei, payment_id: "601")

    assert @workspace.reload.destroy
  end

  test "apagar o documento não devolve a cota" do
    assert access.allows?(:documents)
    10.times { @workspace.documents.new(source: "web", status: "pending").save!(validate: false) }

    @workspace.documents.destroy_all

    refute access.allows?(:documents)
  end

  test "cartão autorizado só libera depois da cobrança aprovada" do
    Aionis::Billing::Trial.ensure!(@workspace)
    travel 30.days do
      _, checkout = subscribe_card!
      refute access.active?
      assert_nil subscription.founder_until

      @mp.charge!(checkout.provider_id, payment_id: "81", amount: 49.9)
      Aionis::Billing::Sync.authorized_payment("81")
      assert access.active?
    end
  end

  test "recusado e assinado de novo não ganha dias de folga" do
    Aionis::Billing::Trial.ensure!(@workspace)
    travel 30.days do
      _, first = subscribe_card!
      @mp.charge!(first.provider_id, payment_id: "82", amount: 49.9, status: "rejected")
      Aionis::Billing::Sync.authorized_payment("82")
      refute access.active?
    end
    travel 35.days do
      subscribe_card!
      refute access.active?
    end
  end

  test "assinatura trocada é cancelada mesmo se a primeira tentativa falhar" do
    _, old = subscribe_card!(@cpf)
    checkout!(@workspace, @mei, "card")
    novo = @workspace.billing_checkouts.order(:id).last
    @mp.authorize!(novo.provider_id)
    @mp.down = true
    Aionis::Billing::Sync.subscription(novo.provider_id)
    refute old.reload.closed?

    @mp.down = false
    Aionis::Billing::Sync.all

    assert old.reload.closed?
    assert_includes @mp.updated, [ old.provider_id, { "status" => "cancelled" } ]
    assert_equal novo.provider_id, subscription.mp_preapproval_id
  end

  test "apagar o espaço cancela a cobrança antes; sem confirmação não apaga" do
    _, checkout = subscribe_card!
    @mp.down = true

    refute @workspace.reload.destroy
    assert Workspace.exists?(@workspace.id)
    assert_equal 1, @workspace.billing_checkouts.count

    @mp.down = false
    assert @workspace.reload.destroy
    assert_includes @mp.updated, [ checkout.provider_id, { "status" => "cancelled" } ]
  end

  test "assinatura das notificações do Mercado Pago" do
    provider = Aionis::Integrations::Payments::MercadoPagoProvider.new(webhook_secret: "segredo")
    mac = OpenSSL::HMAC.hexdigest("SHA256", "segredo", "id:123;request-id:abc;ts:1700;")
    header = "ts=1700,v1=#{mac}"

    assert provider.valid_signature?(signature: header, request_id: "abc", data_id: "123")
    refute provider.valid_signature?(signature: header, request_id: "abc", data_id: "124")
    refute provider.valid_signature?(signature: "ts=1700", request_id: "abc", data_id: "123")
    refute Aionis::Integrations::Payments::MercadoPagoProvider.new({}).valid_signature?(signature: header, request_id: "abc", data_id: "123")
  end
end

class Aionis::BillingOwnerTestPriceTest < ActiveSupport::TestCase
  include BillingHelpers

  setup do
    create_plans!
    enable_billing!
    @user = create_user!
    @workspace = Workspace.create!(name: "Loja", kind: "mei", owner: @user)
  end

  teardown { Aionis::Integrations.reset! }

  def pix_checkout
    checkout!(@workspace.reload, @mei, "pix")
    @workspace.billing_checkouts.order(:id).last
  end

  test "Pix da conta admin sai pelo valor de teste, libera o plano e não gasta vaga de fundador" do
    @user.update!(admin: true)
    checkout = pix_checkout
    @mp.pay!(checkout.reference, payment_id: "900", amount: checkout.amount_cents / 100.0)
    Aionis::Billing::Sync.payment("900")

    assert_equal 100, checkout.amount_cents
    subscription = @workspace.reload.subscription
    assert subscription.active?
    assert_nil subscription.founder_until
  end

  test "cliente paga o preço normal" do
    assert_operator pix_checkout.amount_cents, :>, 100
  end

  test "cartão não usa o valor de teste" do
    @user.update!(admin: true)
    checkout!(@workspace, @mei, "card")

    assert_operator @workspace.billing_checkouts.order(:id).last.amount_cents, :>, 100
  end

  test "empresa não assina plano de pessoa física nem de MEI" do
    empresa = Workspace.create!(name: "Firma", kind: "empresa", owner: create_user!)

    assert_equal "Este plano não serve para este tipo de espaço.", checkout!(empresa, Plan.find_by!(slug: "cpf"), "card").error
    mei = Workspace.create!(name: "Oficina", kind: "mei", owner: create_user!)
    assert_equal "Este plano não serve para este tipo de espaço.", checkout!(mei, Plan.find_by!(slug: "cpf_plus"), "card").error
    assert_nil checkout!(mei, Plan.find_by!(slug: "empresa"), "card").error
  end

  test "teste grátis de empresa começa no plano de empresa" do
    empresa = Workspace.create!(name: "Firma", kind: "empresa", owner: create_user!)

    assert_equal "empresa", Aionis::Billing::Trial.ensure!(empresa).plan.slug
  end
end
