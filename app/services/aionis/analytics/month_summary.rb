# frozen_string_literal: true

module Aionis
  module Analytics
    # Um mês do espaço, para quem vai fechar a contabilidade. Mesmas regras de
    # caixa do painel do dono, para os números baterem.
    class MonthSummary < Base
      Result = Struct.new(
        :income_cents, :expense_cents, :balance_cents,
        :payables_cents, :overdue_payables_count, :receivables_cents, :overdue_receivables_count,
        :pending_count, :uncategorized_count, :unread_documents_count, :categories,
        keyword_init: true
      )

      def call
        from, to = month_range(on)
        cash     = in_range(realized, from, to)
        entries  = in_range(workspace.financial_transactions.where.not(status: "cancelled"), from, to)
        payables, receivables = workspace.financial_transactions.payables, workspace.financial_transactions.receivables
        income, expense = sum_cents(cash.where(kind: "income")), sum_cents(cash.where(kind: "expense"))

        Result.new(
          income_cents: income, expense_cents: expense, balance_cents: income - expense,
          payables_cents: payables.sum(FinancialTransaction::OPEN_CENTS).to_i,
          overdue_payables_count: payables.overdue.count,
          receivables_cents: receivables.sum(FinancialTransaction::OPEN_CENTS).to_i,
          overdue_receivables_count: receivables.overdue.count,
          pending_count: entries.where(status: "pending").count,
          uncategorized_count: entries.where(category_id: nil).count,
          unread_documents_count: workspace.documents.where(status: %w[review pending failed]).count,
          categories: expenses_by_category(cash.where(kind: "expense"), expense)
        )
      end

      private

      # [nome, centavos, % das saídas], da maior para a menor.
      def expenses_by_category(relation, total)
        names = Category.where(id: relation.select(:category_id)).pluck(:id, :name).to_h
        relation.group(:category_id).sum(FinancialTransaction::CASH_CENTS)
                .map { |id, cents| [ names[id] || "Sem categoria", cents.to_i, pct(cents, total) ] }
                .sort_by { |_, cents, _| -cents }
      end
    end
  end
end
