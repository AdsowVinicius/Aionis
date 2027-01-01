require "test_helper"
require_relative "../support/billing_helpers"

# Excluir a conta com tudo o que ela pode ter: dados, arquivos e cobrança.
class AccountDeletionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include BillingHelpers

  setup do
    create_plans!
    enable_billing!
    @user = create_user!("del")
    @workspace = Workspace.create!(name: "Loja", kind: "mei", owner: @user, whatsapp_number: "11 98888-7777")
  end

  teardown { Aionis::Integrations.reset! }

  def fill(workspace)
    category = workspace.categories.create!(name: "C", kind: "expense")
    workspace.categories.create!(name: "Sub", kind: "expense", parent: category)
    counterparty = workspace.counterparties.create!(name: "F", kind: "supplier")
    workspace.category_rules.create!(name: "R", category: category, counterparty: counterparty)

    document = workspace.documents.new(source: "web", status: "pending", counterparty: counterparty)
    document.file.attach(io: File.open(Rails.root.join("test/fixtures/files/sample.pdf")),
                         filename: "nota.pdf", content_type: "application/pdf")
    document.save!
    document.document_extractions.create!(workspace: workspace, status: "extracted", raw_text: "TOTAL 10")

    transaction = workspace.financial_transactions.create!(
      kind: "expense", origin: "document", status: "confirmed", description: "Compra", amount_cents: 100,
      category: category, counterparty: counterparty, document: document
    )

    channel = WorkspaceChannel.provision(workspace, provider: "meta_cloud")
    incoming = channel.incoming_messages.create!(workspace: workspace, wa_message_id: "w1", kind: "text",
                                                 text: "oi", document: document)
    channel.outgoing_messages.create!(workspace: workspace, incoming_message: incoming, to_number: "55119",
                                      body: "olá")
    workspace.agent_messages.create!(channel: "portal", role: "user", content: "oi")
    workspace.workspace_memories.create!(key: "k", value: "v")

    consent = workspace.consents.create!
    account = workspace.bank_accounts.create!(consent: consent, external_id: "a1")
    bank = workspace.bank_transactions.create!(bank_account: account, external_id: "t1", amount_cents: 100,
                                               direction: "debit")
    workspace.reconciliation_matches.create!(bank_transaction: bank, financial_transaction: transaction)
    workspace.insights.create!(kind: "k")
    workspace.kpi_snapshots.create!(period_label: "2027-01")
    AiInteraction.create!(workspace: workspace, provider: "fake", prompt: "dado do cliente")
    document
  end

  def subscribe_by_card(workspace)
    checkout!(workspace, @mei, "card")
    preapproval = workspace.billing_checkouts.last.provider_id
    @mp.authorize!(preapproval)
    Aionis::Billing::Sync.subscription(preapproval)
    preapproval
  end

  test "apaga dados, arquivos e cobrança; guarda só a impressão do número" do
    document = fill(@workspace)
    preapproval = subscribe_by_card(@workspace)
    sub = @workspace.reload.subscription
    BillingPayment.create!(workspace: @workspace, subscription: sub, plan: @mei, mp_payment_id: "p1",
                           amount_cents: 100, status: "approved", paid_at: Time.current)
    TrialPhone.claim!(@workspace)
    blob = document.file.blob
    id = @workspace.id

    perform_enqueued_jobs { assert @user.destroy }

    assert_equal "cancelled", @mp.subscriptions[preapproval]["status"]
    assert_not User.exists?(@user.id)
    assert_not Workspace.exists?(id)
    ActiveRecord::Base.connection.tables.each do |table|
      next unless ActiveRecord::Base.connection.column_exists?(table, :workspace_id)

      count = ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM #{table} WHERE workspace_id = #{id.to_i}")
      assert_equal 0, count, "sobrou dado em #{table}"
    end
    assert_not ActiveStorage::Blob.exists?(blob.id)
    assert_not blob.service.exist?(blob.key), "o arquivo ficou no disco"
    assert TrialPhone.exists?(user_id: @user.id)
  end

  test "pix ou boleto ainda não pago não impede a exclusão" do
    checkout!(@workspace, @cpf, "pix")

    assert @user.destroy
    assert_not BillingCheckout.where(workspace_id: @workspace.id).exists?
  end

  test "se o cartão não puder ser cancelado, nada é apagado" do
    fill(@workspace)
    second = Workspace.create!(name: "Segundo", kind: "cpf", owner: @user)
    preapproval = subscribe_by_card(second)
    @mp.down = true

    assert_no_difference [ "User.count", "Workspace.count", "Document.count", "FinancialTransaction.count",
                           "WorkspaceUser.count", "AuditLog.count" ] do
      assert_not @user.destroy
    end
    assert_equal "authorized", @mp.subscriptions[preapproval]["status"]
  end

  test "participar do espaço de outra pessoa não apaga o espaço dela" do
    other = create_user!("dono")
    theirs = Workspace.create!(name: "Deles", kind: "empresa", owner: other)
    theirs.workspace_users.create!(user: @user, role: "member")

    assert @user.destroy

    assert Workspace.exists?(theirs.id)
    assert_equal [ other.id ], theirs.workspace_users.pluck(:user_id)
  end
end
