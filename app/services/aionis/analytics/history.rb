# frozen_string_literal: true

module Aionis
  module Analytics
    # Receita, despesa e resultado mês a mês por ano (até quatro anos), para o
    # mapa de resultado e a comparação entre anos. Mês sem movimento fica nil.
    class History < Base
      Result = Struct.new(:years, keyword_init: true)
      Year = Struct.new(:year, :months, keyword_init: true) do
        def filled = months.compact
        def income_cents = filled.sum { |m| m[:income_cents] }
        def expense_cents = filled.sum { |m| m[:expense_cents] }
        def balance_cents = income_cents - expense_cents
      end

      def call
        from = Date.new(on.year - 3, 1, 1)
        month_sql = "date_trunc('month', #{DATE_SQL})::date"
        totals = in_range(realized, from, on)
                   .group(Arel.sql(month_sql), :kind)
                   .sum(FinancialTransaction::CASH_CENTS)

        by_year = Hash.new { |hash, year| hash[year] = Array.new(12) }
        totals.each do |(month, kind), cents|
          slot = by_year[month.year][month.month - 1] ||= { income_cents: 0, expense_cents: 0, balance_cents: 0 }
          slot[:"#{kind}_cents"] = cents.to_i
          slot[:balance_cents] = slot[:income_cents] - slot[:expense_cents]
        end

        Result.new(years: by_year.keys.sort.map { |year| Year.new(year: year, months: by_year[year]) })
      end
    end
  end
end
