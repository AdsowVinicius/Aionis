require "test_helper"
require_relative "../../support/open_finance_helpers"

class Webhooks::PluggyControllerTest < ActionDispatch::IntegrationTest
  include OpenFinanceHelpers
  include ActiveJob::TestHelper

  setup { setup_open_finance! }
  teardown do
    ENV.delete("OPEN_FINANCE_ENABLED")
    Aionis::Integrations.reset!
  end

  def notify(event, id: SecureRandom.uuid, item: "item-1", secret: "s3gredo", **extra)
    post pluggy_webhook_path, params: { event: event, eventId: id, itemId: item, **extra }.to_json,
                              headers: { "Content-Type" => "application/json", "X-Webhook-Secret" => secret }
  end

  test "sem o segredo certo não entra nada" do
    consent!
    notify("item/deleted", secret: "errado")

    assert_response :unauthorized
    assert_equal 0, OpenFinanceEvent.count
    assert_no_enqueued_jobs
  end

  test "provedor desligado recusa" do
    Aionis::Integrations.override(:open_finance, Aionis::Integrations::OpenFinance::NullProvider.new)
    notify("item/updated")
    assert_response :unauthorized
  end

  test "mesmo evento entregue duas vezes é processado uma vez" do
    consent!
    assert_enqueued_jobs 1, only: Aionis::OpenFinance::WebhookJob do
      notify("item/updated", id: "ev-1")
    end
    perform_enqueued_jobs
    assert OpenFinanceEvent.sole.processed?

    assert_no_enqueued_jobs only: Aionis::OpenFinance::WebhookJob do
      notify("item/updated", id: "ev-1")
    end
    assert_response :success
    assert_equal 1, OpenFinanceEvent.count
  end

  test "evento que não interessa só responde ok" do
    notify("connector/status_updated")
    assert_response :success
    assert_equal 0, OpenFinanceEvent.count
  end

  test "erro de login e consentimento vencido viram aviso para reconectar" do
    consent = consent!
    { "login_error" => "INVALID_CREDENTIALS", "waiting_user" => "USER_INPUT_TIMEOUT",
      "expired" => "USER_AUTHORIZATION_EXPIRED", "consent_revoked" => "USER_AUTHORIZATION_REVOKED" }.each do |status, code|
      @of.connect!("item-1", @workspace, status: status, error_code: code)
      perform_enqueued_jobs { notify("item/error") }

      assert_equal status, consent.reload.status
      assert_equal code, consent.metadata["error_code"]
      assert consent.needs_reconnect?
    end
  end

  test "item/updated sincroniza; chave geral desligada ignora" do
    consent!
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", Date.current, 5_000)

    ENV["OPEN_FINANCE_ENABLED"] = "false"
    perform_enqueued_jobs { notify("item/updated") }
    assert_equal 0, @workspace.bank_transactions.count

    ENV.delete("OPEN_FINANCE_ENABLED")
    perform_enqueued_jobs { notify("item/updated") }
    assert_equal 1, @workspace.bank_transactions.count
  end

  def asked_to_connect! = Aionis::OpenFinance::ConsentService.create(@workspace)

  test "cliente fechou a página: item/created completa o pedido de conexão" do
    asked_to_connect!
    @of.connect!("item-5", @workspace)
    perform_enqueued_jobs do
      notify("item/created", item: "item-5", clientUserId: @of.owner_reference(@workspace.id))
    end

    assert_equal "item-5", @workspace.consents.sole.external_id
  end

  test "aviso sem ninguém ter pedido para conectar não cria nem apaga nada" do
    @of.connect!("item-5", @workspace)
    perform_enqueued_jobs do
      notify("item/created", item: "item-5", clientUserId: @of.owner_reference(@workspace.id))
    end

    assert_equal 0, Consent.count
    assert_empty @of.revoked
  end

  test "não acredita no clientUserId da notificação" do
    asked_to_connect!
    other = Workspace.create!(name: "Outro", kind: "mei", owner: create_user!)
    @of.connect!("item-6", other)
    perform_enqueued_jobs do
      notify("item/created", item: "item-6", clientUserId: @of.owner_reference(@workspace.id))
    end

    assert_equal 0, Consent.where.not(external_id: nil).count
  end

  test "item/deleted marca como desconectado sem chamar o provedor" do
    consent = consent!
    perform_enqueued_jobs { notify("item/deleted") }

    assert consent.reload.revoked?
    assert_empty @of.revoked
  end

  test "transactions/deleted remove as movimentações" do
    consent = consent!
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", Date.current, 5_000)
    Aionis::OpenFinance::SyncService.call(consent)

    perform_enqueued_jobs { notify("transactions/deleted", accountId: "acc-1", transactionIds: [ "p1" ]) }

    assert_equal 0, @workspace.bank_transactions.count
  end

  test "plano que não cobre mais: em vez de sincronizar, revoga" do
    consent = consent!
    @workspace.subscription.update_columns(plan_id: @cpf.id)
    perform_enqueued_jobs { notify("item/updated") }

    assert consent.reload.revoked?
    assert_equal [ "item-1" ], @of.revoked
  end
end
