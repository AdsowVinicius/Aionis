require "test_helper"

# O extrato prova o pagamento: a conta em aberto recebe baixa.
class Aionis::OpenFinance::SettlementTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: "S", email: "baixa_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: @user)
    @consent = @workspace.consents.create!(provider: "pluggy", external_id: "item#{SecureRandom.hex(3)}", status: "active")
    @account = @consent.bank_accounts.create!(workspace: @workspace, external_id: "acc1", kind: "checking")
    @due = Date.new(2027, 3, 10)
  end

  def bill(on: @due, due_on: @due)
    @workspace.financial_transactions.create!(kind: "expense", description: "Energia Central", amount_cents: 10_000,
      origin: "manual", status: "confirmed", transacted_on: on, settlement_status: "open", due_on: due_on)
  end

  def bank(on:, description: "PAGTO ENERGIA CENTRAL")
    @account.bank_transactions.create!(workspace: @workspace, external_id: "t#{SecureRandom.hex(3)}",
      amount_cents: 10_000, direction: "debit", posted_on: on, description: description)
  end

  test "par confirmado sozinho dá baixa na conta" do
    conta = bill

    match = Aionis::OpenFinance::Reconciler.call(bank(on: @due))

    assert_equal "confirmed", match.status
    assert conta.reload.settlement_settled?
    assert_equal @due, conta.settled_on
    assert_equal 10_000, @workspace.financial_transactions.cash.sum(:amount_cents)
  end

  test "boleto lido há dias e pago atrasado vira sugestão, e a baixa vem na confirmação" do
    conta = bill(on: @due - 20)

    match = Aionis::OpenFinance::Reconciler.call(bank(on: @due + 9))

    assert_equal "suggested", match.status
    assert conta.reload.settlement_open?

    Aionis::OpenFinance::ReconciliationReview.confirm(match)

    assert conta.reload.settlement_settled?
    assert_equal @due + 9, conta.settled_on
  end

  test "rejeitar o par reabre a conta que ele baixou" do
    conta = bill
    match = Aionis::OpenFinance::Reconciler.call(bank(on: @due))

    Aionis::OpenFinance::ReconciliationReview.reject(match)

    assert conta.reload.settlement_open?
    assert_nil conta.settled_on
  end
end
