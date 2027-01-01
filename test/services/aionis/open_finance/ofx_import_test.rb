require "test_helper"
require_relative "../../../support/ofx_helpers"

class Aionis::OpenFinance::OfxImportTest < ActiveSupport::TestCase
  include OfxHelpers

  setup do
    @user = User.create!(name: "O", email: "ofx_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: @user)
  end

  def import(data, workspace: @workspace) = Aionis::OpenFinance::OfxImport.call(workspace: workspace, data: data)
  def transactions = BankTransaction.where(workspace_id: @workspace.id)

  LINES = [ [ "A1", "20260105", "-50.00", "MERCADO SILVA" ], [ "A2", "20260106", "200.00", "TED RECEBIDA" ] ].freeze

  test "cria a conta e as movimentações, sem criar lançamentos" do
    result = nil
    assert_no_difference -> { FinancialTransaction.count } do
      result = import(ofx(LINES, balance: "10.00"))
    end

    assert result.success?
    assert_equal [ 1, 2, 0 ], [ result.accounts, result.created, result.duplicates ]
    account = @workspace.bank_accounts.sole
    assert_equal "Itaú", account.institution
    assert_equal "ofx", account.source
    assert_equal 1_000, account.balance_cents
    assert_nil account.consent_id
    assert_equal %w[debit credit], transactions.order(:posted_on).pluck(:direction)
  end

  test "importar de novo, ou um período que se sobrepõe, não duplica" do
    import(ofx(LINES))
    again = import(ofx(LINES))
    assert_equal [ 0, 2 ], [ again.created, again.duplicates ]

    overlap = import(ofx(LINES.last(1) + [ [ "A3", "20260107", "-5.00", "TARIFA" ] ]))
    assert_equal [ 1, 1 ], [ overlap.created, overlap.duplicates ]
    assert_equal 1, @workspace.bank_accounts.count
    assert_equal 3, transactions.count
  end

  test "sem FITID usa a impressão, e linhas idênticas continuam sendo duas" do
    lines = [ [ nil, "20260105", "-7.00", "CAFE" ], [ nil, "20260105", "-7.00", "CAFE" ] ]
    assert_equal 2, import(ofx(lines)).created
    assert_equal 0, import(ofx(lines)).created
    assert_equal 2, transactions.count
  end

  test "FITID repetido em movimentações diferentes não apaga nenhuma" do
    lines = [ [ "1", "20260105", "-7.00", "CAFE" ], [ "1", "20260106", "-9.00", "ALMOCO" ] ]
    assert_equal 2, import(ofx(lines)).created
  end

  test "banco que troca o FITID a cada exportação não duplica" do
    import(ofx([ [ "x1", "20260105", "-7.00", "CAFE" ] ]))
    result = import(ofx([ [ "y9", "20260105", "-7.00", "CAFE" ] ]))

    assert_equal 0, result.created
    assert_equal 1, transactions.count
  end

  test "concilia com o lançamento existente" do
    lancamento = @workspace.financial_transactions.create!(kind: "expense", description: "Mercado Silva",
                                                           amount_cents: 5_000, origin: "manual", status: "pending",
                                                           transacted_on: Date.new(2026, 1, 5))
    import(ofx(LINES))

    bt = transactions.find_by!(amount_cents: 5_000)
    assert bt.matched?
    assert_equal lancamento.id, bt.financial_transaction_id
  end

  test "arquivo inválido não grava nada" do
    result = import("isto não é um extrato")

    refute result.success?
    assert_equal 0, @workspace.bank_accounts.count
  end

  test "cada espaço tem suas contas e movimentações" do
    other = Workspace.create!(name: "Outro", kind: "cpf", owner: @user)
    import(ofx(LINES))
    result = import(ofx(LINES), workspace: other)

    assert_equal 2, result.created
    assert_equal 2, other.bank_transactions.count
    assert_equal 2, transactions.count
  end

  test "apagar o lançamento conciliado devolve a movimentação para sem lançamento" do
    ft = @workspace.financial_transactions.create!(kind: "expense", description: "Mercado Silva", amount_cents: 5_000,
                                                   origin: "manual", status: "pending", transacted_on: Date.new(2026, 1, 5))
    import(ofx(LINES))
    ft.destroy!

    bt = transactions.find_by!(amount_cents: 5_000)
    assert bt.pending?
    assert_nil bt.financial_transaction_id
    assert_equal 0, @workspace.reconciliation_matches.count
  end
end
