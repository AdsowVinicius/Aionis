module Accountant
  # Contas a pagar (?tipo=pagar) e a receber (?tipo=receber).
  class BillsController < BaseController
    SITUATIONS = { "abertas" => "Em aberto", "vencidas" => "Vencidas", "baixadas" => "Baixadas" }.freeze

    def index
      @receivable = params[:tipo] == "receber"
      @situation  = SITUATIONS.key?(params[:situacao]) ? params[:situacao] : "abertas"

      transactions = @workspace.financial_transactions
      open = @receivable ? transactions.receivables : transactions.payables
      @open_cents    = open.sum(FinancialTransaction::OPEN_CENTS).to_i
      @overdue_cents = open.overdue.sum(FinancialTransaction::OPEN_CENTS).to_i

      bills = case @situation
      when "vencidas" then open.overdue.order(:due_on, :id)
      when "baixadas"
        transactions.where(kind: @receivable ? "income" : "expense", settlement_status: "settled")
                    .order(settled_on: :desc, id: :desc)
      else open.order(:due_on, :id)
      end
      @pagy, @bills = pagy(bills.includes(:category, :counterparty))
    end
  end
end
