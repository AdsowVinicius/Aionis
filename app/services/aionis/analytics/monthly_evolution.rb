# frozen_string_literal: true

module Aionis
  module Analytics
    # Evolução mensal de receitas, despesas e saldo nos últimos N meses.
    class MonthlyEvolution < Base
      def initialize(workspace, on: Date.current, months: 12)
        super(workspace, on: on)
        @months = months
      end

      def call
        months = last_months(@months)
        totals = in_range(realized, months.first[0], months.last[1])
                   .group(Arel.sql("to_char(#{DATE_SQL}, 'YYYY-MM')"), :kind)
                   .sum(FinancialTransaction::CASH_CENTS)

        months.map do |_from, _to, label|
          income  = totals[[ label, "income" ]].to_i
          expense = totals[[ label, "expense" ]].to_i
          { label: label, income_cents: income, expense_cents: expense, balance_cents: income - expense }
        end
      end
    end
  end
end
