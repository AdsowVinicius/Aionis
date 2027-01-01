require "test_helper"
require_relative "../../support/open_finance_helpers"

class Workspaces::BankConnectionsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include OpenFinanceHelpers
  include ActiveJob::TestHelper

  setup do
    setup_open_finance!
    sign_in @user
  end

  teardown do
    ENV.delete("OPEN_FINANCE_MAX_CONNECTIONS")
    ENV.delete("OPEN_FINANCE_ENABLED")
    Aionis::Integrations.reset!
  end

  def json = JSON.parse(@response.body)

  test "botão de conectar só aparece para quem pode" do
    get workspace_reconciliations_path(@workspace)
    assert_match "Conectar banco", @response.body

    @workspace.subscription.update!(plan: @cpf)
    get workspace_reconciliations_path(@workspace)
    assert_response :success
    assert_no_match "Conectar banco", @response.body
    assert_match "Importar extrato (OFX)", @response.body

    @workspace.subscription.update!(plan: @mei, status: "trial", trial_ends_at: 3.days.from_now, ends_at: nil)
    get workspace_reconciliations_path(@workspace)
    assert_no_match "Conectar banco", @response.body
  end

  test "gera o token; sem plano, não" do
    post workspace_bank_connections_path(@workspace), as: :json
    assert_response :success
    assert_equal "TK1", json["connect_token"]

    post workspace_bank_connections_path(@workspace), as: :json
    assert_equal 1, @workspace.consents.count, "tentativa abandonada é reaproveitada"

    @workspace.subscription.update!(plan: @cpf)
    post workspace_bank_connections_path(@workspace), as: :json
    assert_response :forbidden
    assert_equal 2, @of.created.size
  end

  test "limite de bancos" do
    ENV["OPEN_FINANCE_MAX_CONNECTIONS"] = "1"
    consent!

    post workspace_bank_connections_path(@workspace), as: :json
    assert_response :unprocessable_entity

    # Conexão criada por fora do limite é apagada no provedor.
    @of.connect!("item-2", @workspace)
    post complete_workspace_bank_connections_path(@workspace), params: { item_id: "item-2" }, as: :json
    assert_response :unprocessable_entity
    assert_equal [ "item-2" ], @of.revoked
  end

  test "confirma a conexão perguntando ao provedor e sincroniza em job" do
    post workspace_bank_connections_path(@workspace), as: :json
    @of.connect!("item-9", @workspace)

    assert_enqueued_with(job: Aionis::OpenFinance::SyncConsentJob) do
      post complete_workspace_bank_connections_path(@workspace), params: { item_id: "item-9" }, as: :json
    end
    assert_response :success
    consent = @workspace.consents.sole
    assert consent.active?
    assert_equal "item-9", consent.external_id
    assert_nil consent.connect_token
  end

  test "chave desligada no meio da reconexão não apaga a conexão existente" do
    consent = consent!(status: "login_error")
    ENV["OPEN_FINANCE_ENABLED"] = "false"

    post complete_workspace_bank_connections_path(@workspace), params: { item_id: "item-1" }, as: :json

    assert_response :forbidden
    assert_empty @of.revoked
    assert consent.reload.connected?
  end

  test "não aceita conexão de outro espaço" do
    other = Workspace.create!(name: "Outro", kind: "mei", owner: create_user!)
    @of.connect!("item-7", other)

    post complete_workspace_bank_connections_path(@workspace), params: { item_id: "item-7" }, as: :json

    assert_response :forbidden
    assert_equal 0, @workspace.consents.count
    assert_empty @of.revoked
  end

  test "reconectar usa a mesma conexão" do
    consent = consent!(status: "login_error")

    get workspace_reconciliations_path(@workspace)
    assert_match "Reconectar", @response.body

    post reconnect_workspace_bank_connection_path(@workspace, consent), as: :json
    assert_equal "item-1", json["update_item"]
    assert_equal [ [ @workspace.id, "item-1" ] ], @of.created
  end

  test "desconectar revoga, mesmo sem o plano; falha do provedor mantém" do
    consent = consent!
    @workspace.subscription.update_columns(plan_id: @cpf.id)

    @of.down = true
    delete workspace_bank_connection_path(@workspace, consent)
    assert consent.reload.active?

    @of.down = false
    delete workspace_bank_connection_path(@workspace, consent)
    assert consent.reload.revoked?
    assert_equal [ "item-1" ], @of.revoked
  end

  test "só o dono mexe; nunca a conexão de outro espaço" do
    consent = consent!
    member = create_user!
    @workspace.workspace_users.create!(user: member, role: "member")
    sign_in member
    delete workspace_bank_connection_path(@workspace, consent)
    assert consent.reload.active?

    sign_in @user
    other = Workspace.create!(name: "Outro", kind: "mei", owner: create_user!)
    foreign = consent!(id: "item-x", workspace: other)
    delete workspace_bank_connection_path(@workspace, foreign)
    assert_response :not_found
  end

  test "pendência de reconexão aparece nos alertas" do
    consent!(status: "expired")

    get workspace_alerts_path(@workspace)
    assert_match "Banco precisa ser reconectado", @response.body
  end
end
