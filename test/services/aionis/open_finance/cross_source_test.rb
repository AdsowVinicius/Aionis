require "test_helper"
require_relative "../../../support/open_finance_helpers"
require_relative "../../../support/ofx_helpers"

# A mesma movimentação vinda do arquivo OFX e da API não pode aparecer duas vezes.
class Aionis::OpenFinance::CrossSourceTest < ActiveSupport::TestCase
  include OpenFinanceHelpers
  include OfxHelpers

  setup do
    setup_open_finance!
    @consent = consent!
    @day = Date.current - 10
  end

  teardown { Aionis::Integrations.reset! }

  def import(lines, **options)
    Aionis::OpenFinance::OfxImport.call(workspace: @workspace, data: ofx(lines, **options))
  end

  def sync(consent = @consent) = Aionis::OpenFinance::SyncService.call(consent)
  def line(id, date, amount, memo) = [ id, date.strftime("%Y%m%d"), amount, memo ]
  def transactions = @workspace.bank_transactions.reload

  test "OFX primeiro, API depois: mesma conta, sem duplicar" do
    import([ line("f1", @day, "-50.00", "MERCADO"), line("f2", @day, "-50.00", "MERCADO"),
             line("f3", @day + 1, "-9.00", "TARIFA") ])
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day, 5_000, description: "Compra no mercado")
    @of.add_transaction("acc-1", "p2", @day, 5_000, description: "Compra no mercado")
    @of.add_transaction("acc-1", "p3", @day + 2, 900, description: "Tarifa bancária") # um dia de diferença
    @of.add_transaction("acc-1", "p4", @day + 3, 1_500, description: "Nova")

    result = sync

    assert_equal 1, result[:transactions]
    assert_equal 4, transactions.count
    account = @workspace.bank_accounts.sole
    assert_equal @consent.id, account.consent_id
    assert account.ofx_ref.present?
  end

  test "API primeiro, OFX depois: sem duplicar, e o resto do arquivo entra" do
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day, 5_000)
    sync

    result = import([ line("f1", @day, "-50.00", "MERCADO"), line("f2", @day - 40, "-3.00", "ANTIGA") ])

    assert_equal [ 1, 1 ], [ result.created, result.duplicates ]
    assert_equal 2, transactions.count
    assert_equal 1, @workspace.bank_accounts.count
    assert_equal 0, import([ line("f1", @day, "-50.00", "MERCADO") ]).created
    assert_equal 0, sync[:transactions]
  end

  test "dia vizinho fora do período do arquivo é outra movimentação" do
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day - 1, 440)
    sync

    assert_equal 1, import([ line("f1", @day, "-4.40", "ONIBUS") ]).created
    assert_equal 2, transactions.count
  end

  test "agência junto do número da conta no OFX ainda é a mesma conta" do
    @of.add_account("item-1", "acc-1")
    sync

    import([ line("f1", @day, "-50.00", "MERCADO") ], account: "0001123456")

    assert_equal 1, @workspace.bank_accounts.count
  end

  test "número em formato irreconhecível: junta pelas movimentações" do
    lines = (1..6).map { |i| line("f#{i}", @day - i, "-#{i}.00", "LOJA #{i}") }
    import(lines, account: "99887766554433")
    @of.add_account("item-1", "acc-1")
    (1..6).each { |i| @of.add_transaction("acc-1", "p#{i}", @day - i, i * 100) }

    assert_equal 0, sync[:transactions]
    assert_equal 1, @workspace.bank_accounts.count
    assert_equal 6, transactions.count
    assert_equal 0, import(lines, account: "99887766554433").created
  end

  test "contas diferentes continuam separadas" do
    import([ line("f1", @day, "-50.00", "MERCADO") ], account: "77777-7")
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day, 5_000)
    sync

    assert_equal 2, @workspace.bank_accounts.count
    assert_equal 2, transactions.count
  end

  test "reconectar o banco (ids novos) não duplica" do
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day, 5_000)
    sync
    Aionis::OpenFinance::ConsentService.new(@workspace).revoke(@consent)

    second = consent!(id: "item-2")
    @of.add_account("item-2", "acc-2")
    @of.add_transaction("acc-2", "n1", @day, 5_000)

    assert_equal 0, sync(second)[:transactions]
    assert_equal 1, transactions.count
    assert_equal second.id, @workspace.bank_accounts.sole.consent_id
  end

  test "a mesma conta em duas conexões ativas é atualizada por uma só" do
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day, 5_000)
    sync

    second = consent!(id: "item-2")
    @of.add_account("item-2", "acc-2")
    @of.add_transaction("acc-2", "n1", @day, 5_000)

    assert_equal({ accounts: 0, transactions: 0 }, sync(second))
    assert_equal 1, transactions.count
  end

  test "movimentação apagada pelo banco sai, menos a que também veio por OFX" do
    @of.add_account("item-1", "acc-1")
    @of.add_transaction("acc-1", "p1", @day, 5_000)
    @of.add_transaction("acc-1", "p2", @day, 700)
    sync
    import([ line("f1", @day, "-50.00", "MERCADO") ])

    Aionis::OpenFinance::TransactionRemoval.call(@consent, [ "p1", "p2" ])

    assert_equal [ 5_000 ], transactions.pluck(:amount_cents)
  end

  test "falha passageira do provedor vira erro para o job tentar de novo" do
    @of.down = true
    assert_raises(Aionis::OpenFinance::TransientError) { sync }
  end

  test "crédito no cartão não é conciliado como receita" do
    @workspace.financial_transactions.create!(kind: "income", description: "Venda", amount_cents: 5_000,
                                              origin: "manual", status: "pending", transacted_on: @day)
    @of.add_account("item-1", "card-1", kind: "credit", bank_code: nil, number: "8670")
    @of.add_transaction("card-1", "c1", @day, 5_000, direction: "credit")
    sync

    assert_equal 0, @workspace.reconciliation_matches.count
  end
end
