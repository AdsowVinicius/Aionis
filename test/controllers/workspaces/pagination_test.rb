require "test_helper"

# Com anos de história as listas não podem despejar tudo numa tela só.
class Workspaces::PaginationTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    user = User.create!(name: "P", email: "pag_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @ws = Workspace.create!(name: "Muito movimento", kind: "mei", owner: user)
    sign_in user
    55.times do |i|
      @ws.financial_transactions.create!(kind: "expense", description: "Compra #{format('%02d', i)}", amount_cents: 1_000,
                                         origin: "manual", status: "confirmed", transacted_on: Date.current - i)
    end
  end

  test "lançamentos vêm de 50 em 50, e o filtro continua na outra página" do
    get workspace_financial_transactions_path(@ws, kind: "expense")
    assert_match "Compra 00", response.body
    assert_no_match "Compra 54", response.body
    assert_select "nav[aria-label=Páginas] a[href*=?]", "kind=expense"

    get workspace_financial_transactions_path(@ws, page: 2)
    assert_match "Compra 54", response.body

    get workspace_financial_transactions_path(@ws, page: 99)
    assert_response :success
    assert_match "Compra 54", response.body
  end

  test "a planilha sai completa" do
    get workspace_financial_transactions_path(@ws, format: :csv)
    assert_match "Compra 00", response.body
    assert_match "Compra 54", response.body
  end

  test "contas pagas também vêm em páginas" do
    @ws.financial_transactions.update_all(settlement_status: "settled", due_on: Date.current, settled_on: Date.current)

    get workspace_payables_path(@ws, filter: "settled")

    assert_response :success
    assert_select "nav[aria-label=Páginas]"
  end
end
