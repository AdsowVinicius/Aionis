module Accountant
  class FinancialTransactionsController < BaseController
    def index
      transactions = @workspace.financial_transactions.includes(:category, :counterparty)
      unless whole_period?
        transactions = transactions.where("#{Aionis::Analytics::Base::DATE_SQL} BETWEEN ? AND ?", month, month.end_of_month)
      end
      transactions = transactions.order(transacted_on: :desc, created_at: :desc, id: :desc)
      return send_csv(transactions) if request.format.csv?

      @pagy, @transactions = pagy(transactions)
    end

    private

    def send_csv(transactions)
      period = whole_period? ? "tudo" : month.strftime("%Y-%m")
      @access.record_download!("Contador baixou os lançamentos (#{period})")
      send_data Aionis::Exports::TransactionsCsv.call(transactions, dates: true),
                filename: "#{@workspace.name.parameterize.presence || 'espaco'}-lancamentos-#{period}.csv",
                type: "text/csv; charset=utf-8"
    end
  end
end
