require "test_helper"

# Banco mostra menos que a conta: retenção, split payment ou pagamento em partes.
# Nunca baixa sozinho; o usuário diz se foi o total ou só uma parte.
class Aionis::OpenFinance::PartialSettlementTest < ActiveSupport::TestCase
  Review = Aionis::OpenFinance::ReconciliationReview

  setup do
    @user = User.create!(name: "P", email: "parcial_#{SecureRandom.hex(4)}@t.test", password: "senha1234")
    @workspace = Workspace.create!(name: "WS", kind: "empresa", owner: @user)
    @consent = @workspace.consents.create!(provider: "pluggy", external_id: "item#{SecureRandom.hex(3)}", status: "active")
    @account = @consent.bank_accounts.create!(workspace: @workspace, external_id: "acc1", kind: "checking")
    @due = Date.new(2027, 3, 10)
  end

  # Sem fornecedor, sem CPF/CNPJ, sem categoria: nada disso é exigido.
  def bill(amount: 100_000, kind: "income", description: "Consultoria Alfa", due_on: @due, **attrs)
    @workspace.financial_transactions.create!(kind: kind, description: description, amount_cents: amount,
      origin: "manual", status: "confirmed", transacted_on: due_on, settlement_status: "open", due_on: due_on, **attrs)
  end

  def bank(amount, on: @due, description: "PIX RECEBIDO ALFA", direction: "credit", account: @account)
    account.bank_transactions.create!(workspace: @workspace, external_id: "t#{SecureRandom.hex(4)}",
      amount_cents: amount, direction: direction, posted_on: on, description: description)
  end

  def reconcile(transaction) = Aionis::OpenFinance::Reconciler.call(transaction)

  def cash = @workspace.financial_transactions.cash.sum(FinancialTransaction::CASH_CENTS)

  def open_total = @workspace.financial_transactions.receivables.sum(FinancialTransaction::OPEN_CENTS)

  # --- Valor líquido ---

  test "valor menor nunca baixa sozinho, mesmo com data e descrição iguais" do
    conta = bill

    match = reconcile(bank(90_000))

    assert_equal "suggested", match.status
    assert_operator match.score, :<, Aionis::OpenFinance::Reconciler::AUTO_CONFIRM_MIN
    assert_includes match.reasons, "valor menor que o da conta"
    assert conta.reload.settlement_open?
    assert_nil conta.paid_cents
    assert_equal 0, cash
  end

  test "confirmar valor menor exige dizer se foi o total ou uma parte" do
    conta = bill
    match = reconcile(bank(90_000))

    error = assert_raises(Review::Error) { Review.confirm(match) }

    assert_match "total", error.message
    assert match.reload.suggested?
    assert match.bank_transaction.reload.pending?
    assert conta.reload.settlement_open?
  end

  test "líquido: dá baixa, registra a diferença e o saldo conta só o que entrou" do
    conta = bill
    match = reconcile(bank(90_000, on: @due + 2))

    Review.confirm(match, mode: "net")

    conta.reload
    assert conta.settlement_settled?
    assert_equal @due + 2, conta.settled_on
    assert_equal 100_000, conta.amount_cents, "o valor da nota não muda"
    assert_equal 90_000, conta.paid_cents
    assert_equal 10_000, conta.difference_cents
    assert_equal 90_000, cash
    assert_equal 0, open_total
    assert_equal 90_000, match.reload.applied_cents
    assert_includes match.reasons, Aionis::OpenFinance::Settlement::NET_MARK
  end

  test "líquido numa conta a pagar" do
    conta = bill(kind: "expense", description: "Serviço Beta")
    match = reconcile(bank(88_000, direction: "debit", description: "PAGTO BETA"))

    Review.confirm(match, mode: "net")

    assert_equal 12_000, conta.reload.difference_cents
    assert_equal 88_000, cash
  end

  test "CNPJ no lugar do nome não faz o banco citar a conta" do
    bill(description: "Venda", counterparty_name_snapshot: "CNPJ 12.345.678/0001-90")

    assert_nil reconcile(bank(4_500, description: "PIX CNPJ 99.888.777/0001-11"))
  end

  test "linha apagada pelo banco devolve à conta o que ela tinha pago" do
    conta = bill
    line  = bank(30_000)
    line.update!(api_key: "p9")
    Review.confirm(reconcile(line), mode: "partial")
    assert_equal 30_000, conta.reload.paid_cents

    Aionis::OpenFinance::TransactionRemoval.call(@consent, [ "p9" ])

    assert_nil conta.reload.paid_cents
    assert conta.settlement_open?
    assert_equal 0, cash
  end

  test "perto da data e quase o mesmo valor vira sugestão mesmo sem o banco citar a conta" do
    bill

    assert_equal "suggested", reconcile(bank(79_000, description: "TED 123"))&.status
  end

  test "valor pequeno sem relação com a conta não vira sugestão" do
    bill(kind: "expense", description: "Aluguel do galpão", counterparty_name_snapshot: "Imobiliária Gama LTDA")

    assert_nil reconcile(bank(4_500, direction: "debit", description: "PADARIA LTDA"))
    assert_nil reconcile(bank(79_000, on: @due + 20, direction: "debit", description: "OUTRA COISA"))
  end

  test "rejeitar a baixa por valor menor reabre a conta" do
    conta = bill
    match = reconcile(bank(90_000))
    Review.confirm(match, mode: "net")

    Review.reject(match)

    conta.reload
    assert conta.settlement_open?
    assert_nil conta.paid_cents
    assert_nil conta.settled_on
    assert match.bank_transaction.reload.pending?
    assert_equal 0, cash
    assert_equal [], match.reload.reasons & Aionis::OpenFinance::Settlement::MARKS
  end

  # --- Em partes ---

  test "em partes: mostra o que falta e baixa quando a última parte chega" do
    conta = bill
    first = reconcile(bank(40_000, on: @due - 1))

    Review.confirm(first, mode: "partial")

    conta.reload
    assert conta.settlement_open?
    assert conta.partially_paid?
    assert_equal 60_000, conta.remaining_cents
    assert_equal 40_000, cash
    assert_equal 60_000, open_total

    # Bem depois do vencimento, e igual ao que falta: ainda assim pede confirmação.
    second = reconcile(bank(60_000, on: @due + 45))
    assert_equal "suggested", second.status
    assert_includes second.reasons, "valor igual ao que falta"

    Review.confirm(second)

    conta.reload
    assert conta.settlement_settled?
    assert_equal @due + 45, conta.settled_on
    assert_equal 100_000, conta.paid_cents
    assert_equal 0, conta.difference_cents
    assert_equal 100_000, cash
    assert_equal 2, conta.bank_transactions.count
  end

  test "parte que chega no mesmo dia e com descrição igual ao que falta não confirma sozinha" do
    bill
    Review.confirm(reconcile(bank(40_000)), mode: "partial")

    second = reconcile(bank(60_000, description: "PIX CONSULTORIA ALFA"))

    assert_equal "suggested", second.status
    assert_operator second.score, :<, Aionis::OpenFinance::Reconciler::AUTO_CONFIRM_MIN
  end

  test "duas partes importadas juntas: confirmar a primeira refaz a sugestão da segunda" do
    conta = bill
    first_bank = bank(40_000, on: @due - 1)
    second_bank = bank(60_000)
    first = reconcile(first_bank)
    reconcile(second_bank)

    Review.confirm(first, mode: "partial")

    second = second_bank.reconciliation_matches.suggested.sole
    assert_equal conta.id, second.financial_transaction_id
    assert_includes second.reasons, "valor igual ao que falta"
  end

  test "desfazer uma das partes devolve só o valor dela" do
    conta = bill
    first = reconcile(bank(40_000))
    Review.confirm(first, mode: "partial")
    second = reconcile(bank(60_000))
    Review.confirm(second)

    Review.reject(first)

    conta.reload
    assert conta.settlement_open?
    assert_equal 60_000, conta.paid_cents
    assert_equal 40_000, conta.remaining_cents
  end

  test "marcar como pago o restante vale a conta inteira e não é desfeito pelo extrato" do
    conta = bill
    first = reconcile(bank(40_000))
    Review.confirm(first, mode: "partial")

    conta.reload.settle!
    assert_nil conta.paid_cents
    assert_equal 100_000, cash

    Review.reject(first.reload)
    assert conta.reload.settlement_settled?
    assert_equal 100_000, cash
  end

  test "encerrar uma conta paga em parte registra o que faltou" do
    conta = bill
    Review.confirm(reconcile(bank(40_000, on: @due - 2)), mode: "partial")

    conta.reload.settle_with_difference!

    assert conta.settlement_settled?
    assert_equal @due - 2, conta.settled_on
    assert_equal 60_000, conta.difference_cents
    assert_equal 40_000, cash
  end

  test "clique repetido não soma a parte duas vezes" do
    conta = bill
    match = reconcile(bank(40_000))

    Review.confirm(match, mode: "partial")
    Review.confirm(ReconciliationMatch.find(match.id), mode: "partial")

    assert_equal 40_000, conta.reload.paid_cents
  end

  test "sugestão antiga maior que o que falta é recusada" do
    conta = bill
    stale = reconcile(bank(80_000))
    Review.link(bank(50_000, description: "OUTRO"), conta, mode: "partial")
    # release_competing apagou a antiga; recria como a tela aberta em outra aba teria.
    stale = @workspace.reconciliation_matches.create!(bank_transaction_id: stale.bank_transaction_id,
      financial_transaction: conta, score: 70, status: "suggested")

    assert_raises(Review::Error) { Review.confirm(stale, mode: "net") }
    assert_equal 50_000, conta.reload.paid_cents
  end

  # --- Valor idêntico ---

  test "valor idêntico continua baixando sozinho, sem guardar valor parcial" do
    conta = bill

    match = reconcile(bank(100_000))

    assert_equal "confirmed", match.status
    assert conta.reload.settlement_settled?
    assert_nil conta.paid_cents
    assert_equal 0, conta.difference_cents
    assert_equal 100_000, cash
  end

  test "havendo conta de valor idêntico, ela vale antes da de valor maior" do
    bill(amount: 100_000)
    exata = bill(amount: 90_000, description: "Projeto Delta")

    match = reconcile(bank(90_000, description: "PIX DELTA"))

    assert_equal exata.id, match.financial_transaction_id
    assert_equal "confirmed", match.status
  end

  # --- Ligação manual ---

  test "ligar à mão um valor que o casador não sugeriu" do
    conta = bill
    movimento = bank(30_000, on: @due + 90, description: "DEPOSITO")
    assert_nil reconcile(movimento)

    match = Review.link(movimento, conta, mode: "partial")

    assert match.confirmed?
    assert_equal "user", match.matched_by
    assert movimento.reload.matched?
    assert_equal 70_000, conta.reload.remaining_cents
  end

  test "ligar à mão recusa o tipo errado, valor maior e conta que não está aberta" do
    receber = bill(amount: 10_000)

    assert_raises(Review::Error) { Review.link(bank(5_000, direction: "debit"), receber, mode: "net") }
    assert_raises(Review::Error) { Review.link(bank(20_000), receber, mode: "net") }

    receber.settle!
    assert_raises(Review::Error) { Review.link(bank(5_000), receber, mode: "net") }
    assert_equal 0, ReconciliationMatch.where(workspace: @workspace).count, "recusa não deixa par pela metade"
  end

  test "ligar à mão recusa crédito do cartão" do
    cartao = @consent.bank_accounts.create!(workspace: @workspace, external_id: "card", kind: "credit")

    assert_raises(Review::Error) { Review.link(bank(5_000, account: cartao), bill, mode: "partial") }
  end

  test "um par rejeitado pode ser ligado de novo à mão" do
    conta = bill
    match = reconcile(bank(90_000))
    Review.confirm(match, mode: "partial")
    Review.reject(match)

    Review.link(match.bank_transaction.reload, conta.reload, mode: "net")

    assert conta.reload.settlement_settled?
    assert_equal 90_000, conta.paid_cents
    assert_equal 1, ReconciliationMatch.where(workspace: @workspace).count
  end

  # --- Regras da conta ---

  test "o valor da conta não pode ficar abaixo do que já foi pago" do
    conta = bill
    Review.confirm(reconcile(bank(40_000)), mode: "partial")

    assert_not conta.reload.update(amount_cents: 30_000)
    assert_match "já foi recebido", conta.errors.full_messages.to_sentence
  end

  test "excluir uma conta paga em parte devolve as movimentações ao extrato" do
    conta = bill
    match = reconcile(bank(40_000))
    Review.confirm(match, mode: "partial")
    movimento = match.bank_transaction

    conta.reload.destroy!

    assert movimento.reload.pending?
    assert_nil movimento.financial_transaction_id
  end

  # --- Relatórios ---

  test "painel, alertas, previsão e assistente contam o que passou e o que falta" do
    travel_to @due do
      conta = bill(due_on: @due + 3)
      Review.confirm(reconcile(bank(40_000)), mode: "partial")

      kpis = Aionis::Analytics::Kpis.new(@workspace).call
      assert_equal 40_000, kpis.income_cents
      assert_equal 60_000, kpis.upcoming_receivables_cents

      alert = Workspaces::AlertsSummary.new(@workspace).all.find { |a| a.kind == :receivables_due_soon }
      assert_equal 60_000, alert.amount_cents

      csv = Aionis::Exports::TransactionsCsv.call(@workspace.financial_transactions)
      assert_match "Pago/recebido (R$)", csv
      assert_match "400,00", csv

      Review.confirm(reconcile(bank(55_000)), mode: "net")
      assert_equal 5_000, conta.reload.difference_cents
      assert_equal 95_000, Aionis::Analytics::Kpis.new(@workspace).call.income_cents
    end
  end
end
