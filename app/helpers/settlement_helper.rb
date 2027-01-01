# Baixa em partes e por valor menor: textos e opções das telas.
module SettlementHelper
  # O que falta numa conta paga em parte, ou a diferença de uma baixa por valor menor.
  def settlement_note(transaction)
    if transaction.partially_paid?
      "falta #{format_brl(transaction.remaining_cents)}"
    elsif transaction.difference_cents.positive?
      "diferença de #{format_brl(transaction.difference_cents)}"
    end
  end

  def paid_word(transaction) = transaction.income? ? "recebido" : "pago"

  # Contas que uma movimentação do banco pode baixar, as de valor mais próximo primeiro.
  def bill_options(bank_transaction, bills)
    return [] if bank_transaction.direction == "credit" && bank_transaction.bank_account.credit_card?

    amount = bank_transaction.amount_cents
    fitting = bills.select { |b| b.kind == bank_transaction.financial_kind && b.remaining_cents >= amount }
    fitting.min_by(30) { |b| [ b.remaining_cents - amount, b.due_on || Date.current ] }.map do |b|
      [ "#{b.description.truncate(40)} · falta #{format_brl(b.remaining_cents)} · vence #{b.due_on&.strftime('%d/%m/%Y')}", b.id ]
    end
  end
end
