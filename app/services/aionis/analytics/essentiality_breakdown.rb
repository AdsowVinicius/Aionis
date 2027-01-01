# frozen_string_literal: true

module Aionis
  module Analytics
    # Distribuição das despesas por essencialidade (essencial → supérfluo).
    class EssentialityBreakdown < Base
      LABELS = FinancialTransaction::ESSENTIALITIES # essential/operational_important/non_essential/superfluous/review

      Result = Struct.new(
        :total_cents, :by_essentiality, :essential_cents, :superfluous_cents,
        :essential_ratio, :superfluous_ratio, :unclassified_cents,
        keyword_init: true
      )

      def initialize(workspace, on: Date.current, period: :all, from: nil)
        super(workspace, on: on)
        @period = period
        @from   = from
      end

      def call
        scope = @period == :month ? in_range(expenses, *month_range(on)) : expenses
        scope = in_range(expenses, @from, on) if @from
        grouped = scope.group(:essentiality).sum(FinancialTransaction::CASH_CENTS)
        grouped = grouped.transform_values(&:to_i)
        total   = grouped.values.sum

        by = LABELS.index_with { |k| grouped[k].to_i }

        essential   = by["essential"].to_i + by["operational_important"].to_i
        superfluous = by["superfluous"].to_i + by["non_essential"].to_i

        Result.new(
          total_cents:       total,
          by_essentiality:   by,
          essential_cents:   essential,
          superfluous_cents: superfluous,
          essential_ratio:   pct(essential, total),
          superfluous_ratio: pct(superfluous, total),
          unclassified_cents: grouped[nil].to_i + by["review"].to_i
        )
      end
    end
  end
end
