require "test_helper"
require_relative "../../support/ofx_helpers"

class Workspaces::ReconciliationsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "R", email: "rec_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: @user)
    @consent = @workspace.consents.create!(provider: "pluggy", external_id: "item1", status: "active")
    @account = @consent.bank_accounts.create!(workspace: @workspace, external_id: "acc1", kind: "checking")
    sign_in @user
  end

  def match(status: "suggested")
    ft = @workspace.financial_transactions.create!(kind: "expense", description: "Mercado", amount_cents: 5_000,
                                                   origin: "manual", status: "pending", transacted_on: Date.current)
    bt = @account.bank_transactions.create!(workspace: @workspace, external_id: "t#{SecureRandom.hex(3)}",
                                            amount_cents: 5_000, direction: "debit", posted_on: Date.current, description: "MERCADO")
    @workspace.reconciliation_matches.create!(bank_transaction: bt, financial_transaction: ft,
                                              score: 90, status: status, reasons: ["valor idêntico"])
  end

  test "index lista sugestões" do
    m = match
    get workspace_reconciliations_path(@workspace)
    assert_response :success
    assert_match "MERCADO", @response.body
    assert_match "Confirmar", @response.body
  end

  test "confirmar concilia a transação bancária" do
    m = match
    patch confirm_workspace_reconciliation_path(@workspace, m)
    assert_redirected_to workspace_reconciliations_path(@workspace)

    m.reload
    assert m.confirmed?
    assert_equal "user", m.matched_by
    assert m.bank_transaction.reload.matched?
    assert_equal m.financial_transaction_id, m.bank_transaction.financial_transaction_id
  end

  test "rejeitar marca a sugestão como rejeitada" do
    m = match
    patch reject_workspace_reconciliation_path(@workspace, m)
    assert_redirected_to workspace_reconciliations_path(@workspace)

    m.reload
    assert m.rejected?
    assert m.bank_transaction.reload.pending?
  end

  test "filtra por status" do
    match(status: "confirmed")
    get workspace_reconciliations_path(@workspace, status: "suggested")
    assert_response :success
    assert_match "Nada por aqui", @response.body
  end

  test "não acessa match de outro workspace" do
    other = Workspace.create!(name: "Outro", kind: "empresa", owner: @user)
    consent = other.consents.create!(provider: "pluggy", external_id: "i2", status: "active")
    account = consent.bank_accounts.create!(workspace: other, external_id: "a2", kind: "checking")
    ft = other.financial_transactions.create!(kind: "expense", description: "x", amount_cents: 100, origin: "manual", status: "pending")
    bt = account.bank_transactions.create!(workspace: other, external_id: "z1", amount_cents: 100, direction: "debit")
    m = other.reconciliation_matches.create!(bank_transaction: bt, financial_transaction: ft, score: 90)

    patch confirm_workspace_reconciliation_path(@workspace, m)
    assert_response :not_found
  end
end

class Workspaces::ReconciliationsPartialTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = User.create!(name: "P", email: "parte_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "mei", owner: @user)
    consent = @workspace.consents.create!(provider: "pluggy", external_id: "item1", status: "active")
    @account = consent.bank_accounts.create!(workspace: @workspace, external_id: "acc1", kind: "checking")
    @bill = @workspace.financial_transactions.create!(kind: "income", description: "Consultoria Alfa",
      amount_cents: 100_000, origin: "manual", status: "confirmed", transacted_on: Date.current,
      settlement_status: "open", due_on: Date.current)
    sign_in @user
  end

  def bank(amount, description: "PIX RECEBIDO ALFA")
    @account.bank_transactions.create!(workspace: @workspace, external_id: "t#{SecureRandom.hex(4)}",
      amount_cents: amount, direction: "credit", posted_on: Date.current, description: description)
  end

  test "sugestão de valor menor mostra a diferença e as duas escolhas" do
    Aionis::OpenFinance::Reconciler.call(bank(90_000))

    get workspace_reconciliations_path(@workspace)

    assert_response :success
    assert_match "R$ 100,00 a menos", response.body.squish
    assert_select "button", text: "Foi o total: dar baixa e registrar a diferença"
    assert_select "button", text: /Foi uma parte: ficam faltando R\$\s+100,00/
    assert_select "button", text: "Confirmar", count: 0
  end

  test "confirmar sem escolher avisa e não baixa" do
    match = Aionis::OpenFinance::Reconciler.call(bank(90_000))

    patch confirm_workspace_reconciliation_path(@workspace, match)

    assert_match "total", flash[:alert]
    assert @bill.reload.settlement_open?
  end

  test "foi uma parte: a conta mostra o que falta e permite encerrar com a diferença" do
    match = Aionis::OpenFinance::Reconciler.call(bank(40_000))

    patch confirm_workspace_reconciliation_path(@workspace, match), params: { mode: "partial" }
    assert_equal "Parte registrada. Ainda falta R$ 600,00.", flash[:notice].squish

    get workspace_receivables_path(@workspace)
    assert_match "falta R$ 600,00", response.body.squish

    get workspace_receivable_path(@workspace, @bill)
    assert_match "R$ 600,00", response.body.squish
    assert_match "PIX RECEBIDO ALFA", response.body.squish
    assert_select "button", text: "Marcar o restante como recebido"
    assert_select "button", text: /Dar baixa e registrar diferença de R\$\s+600,00/

    get workspace_financial_transaction_path(@workspace, @bill)
    assert_match "falta R$ 600,00", response.body.squish

    get workspace_financial_transactions_path(@workspace)
    assert_match "falta R$ 600,00", response.body.squish

    patch settle_workspace_receivable_path(@workspace, @bill), params: { difference: 1 }
    assert_equal "Conta baixada. Diferença de R$ 600,00 registrada.", flash[:notice].squish
    assert_equal 60_000, @bill.reload.difference_cents
  end

  test "encerrar com diferença exige pagamento registrado" do
    patch settle_workspace_receivable_path(@workspace, @bill), params: { difference: 1 }

    assert_match "ainda não tem pagamento", flash[:alert]
    assert @bill.reload.settlement_open?
  end

  test "foi o total, e depois desfazer pela aba de confirmadas" do
    match = Aionis::OpenFinance::Reconciler.call(bank(90_000))

    patch confirm_workspace_reconciliation_path(@workspace, match), params: { mode: "net" }
    assert_equal "Conta baixada. Diferença de R$ 100,00 registrada.", flash[:notice].squish

    get workspace_reconciliations_path(@workspace, status: "confirmed")
    assert_match "diferença de R$ 100,00", response.body.squish
    assert_select "button", text: "Desfazer"

    patch reject_workspace_reconciliation_path(@workspace, match)
    assert_match "desfeita", flash[:notice].squish
    assert @bill.reload.settlement_open?
  end

  test "sem lançamento: escolhe a conta e dá baixa em parte" do
    movimento = bank(25_000, description: "DEPOSITO")

    get workspace_reconciliations_path(@workspace, status: "unmatched")
    assert_select "select[name=financial_transaction_id] option[value=?]", @bill.id.to_s

    post link_workspace_reconciliations_path(@workspace),
         params: { bank_transaction_id: movimento.id, financial_transaction_id: @bill.id, mode: "partial" }

    assert_redirected_to workspace_reconciliations_path(@workspace, status: "unmatched")
    assert_equal 75_000, @bill.reload.remaining_cents
  end

  test "não liga movimentação nem conta de outro workspace" do
    other = Workspace.create!(name: "Outro", kind: "empresa", owner: @user)
    alheia = other.financial_transactions.create!(kind: "income", description: "x", amount_cents: 100_000,
      origin: "manual", status: "pending", settlement_status: "open", due_on: Date.current)

    post link_workspace_reconciliations_path(@workspace),
         params: { bank_transaction_id: bank(1_000).id, financial_transaction_id: alheia.id, mode: "partial" }

    assert_equal "Escolha a conta.", flash[:alert]
    assert_nil alheia.reload.paid_cents
  end
end

class Workspaces::ReconciliationsImportTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include OfxHelpers

  setup do
    @user = User.create!(name: "I", email: "imp_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "cpf", owner: @user)
    sign_in @user
  end

  def upload(content, workspace = @workspace)
    file = Tempfile.new([ "extrato", ".ofx" ])
    file.binmode
    file.write(content)
    file.close
    post import_workspace_reconciliations_path(workspace),
         params: { file: Rack::Test::UploadedFile.new(file.path, "application/x-ofx", true) }
  end

  test "importa o arquivo e mostra o que ficou sem lançamento" do
    upload(ofx([ [ "a", "20260105", "-12.34", "PADARIA CENTRAL" ] ]))

    assert_redirected_to workspace_reconciliations_path(@workspace, status: "unmatched")
    follow_redirect!
    assert_match "1 movimentação nova", @response.body
    assert_match "PADARIA CENTRAL", @response.body
    assert_no_match "Conectar banco", @response.body
  end

  test "arquivo ausente, inválido ou grande demais" do
    post import_workspace_reconciliations_path(@workspace)
    assert_match "Escolha o arquivo", flash[:alert]

    upload("não é um extrato")
    assert_match "não parece um extrato OFX", flash[:alert]

    upload("x" * (Aionis::OpenFinance::Ofx::Parser::MAX_BYTES + 1))
    assert_match "5 MB", flash[:alert]
    assert_equal 0, @workspace.bank_transactions.count
  end

  test "não importa em espaço alheio" do
    other = Workspace.create!(name: "Alheio", kind: "cpf",
                              owner: User.create!(name: "X", email: "x_#{SecureRandom.hex(4)}@t.test", password: "senha1234"))
    upload(ofx([ [ "a", "20260105", "-1.00", "x" ] ]), other)

    assert_redirected_to workspaces_path
    assert_equal 0, other.bank_transactions.count
  end

  test "confirmar uma sugestão libera as outras para o mesmo lançamento" do
    @workspace.financial_transactions.create!(kind: "expense", description: "Aluguel", amount_cents: 1_000,
                                              origin: "manual", status: "pending", transacted_on: Date.new(2026, 1, 8))
    upload(ofx([ [ "a", "20260105", "-10.00", "PIX UM" ], [ "b", "20260106", "-10.00", "PIX DOIS" ] ]))
    assert_equal 2, @workspace.reconciliation_matches.suggested.count

    patch confirm_workspace_reconciliation_path(@workspace, @workspace.reconciliation_matches.first)

    assert_equal 1, @workspace.reconciliation_matches.confirmed.count
    assert_equal 0, @workspace.reconciliation_matches.suggested.count
  end
end
