# frozen_string_literal: true

module Aionis
  module Analytics
    # Rankings de despesa: top categorias, fornecedores e centros de custo.
    # Por padrão sobre o mês corrente; passe period: :all para o acumulado.
    class Rankings < Base
      # from: soma desde essa data (gráficos por período); sem ela, vale period.
      def initialize(workspace, on: Date.current, limit: 5, period: :month, from: nil)
        super(workspace, on: on)
        @limit  = limit
        @period = period
        @from   = from
      end

      def call
        { categories: top_categories, counterparties: top_counterparties, cost_centers: top_cost_centers }
      end

      def top_categories
        scoped.where(kind: "expense").where.not(category_id: nil)
              .joins(:category)
              .group("categories.id", "categories.name")
              .order(Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS}) DESC"))
              .limit(@limit)
              .pluck("categories.name", Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS})"), Arel.sql("COUNT(financial_transactions.id)"), "categories.id")
              .map { |name, total, count, id| row(name, total, count, id) }
      end

      def top_counterparties = ranked_people("expense")
      def top_clients        = ranked_people("income")

      def top_cost_centers
        scoped.where(kind: "expense").where.not(cost_center: [nil, ""])
              .group(:cost_center)
              .order(Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS}) DESC"))
              .limit(@limit)
              .pluck(:cost_center, Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS})"), Arel.sql("COUNT(financial_transactions.id)"))
              .map { |name, total, count| row(name, total, count) }
      end

      private

      def ranked_people(kind)
        # Sem cadastro, vale o nome lido da nota.
        name = Arel.sql("COALESCE(counterparties.name, NULLIF(financial_transactions.counterparty_name_snapshot, ''))")
        scoped.where(kind: kind)
              .left_joins(:counterparty)
              .where("COALESCE(counterparties.name, NULLIF(financial_transactions.counterparty_name_snapshot, '')) IS NOT NULL")
              .group(name)
              .order(Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS}) DESC"))
              .limit(@limit)
              .pluck(name, Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS})"), Arel.sql("COUNT(financial_transactions.id)"),
                     Arel.sql("MAX(financial_transactions.counterparty_id)"))
              .map { |label, total, count, id| row(label, total, count, id) }
      end

      def scoped
        return in_range(realized, @from, on) if @from
        return realized if @period == :all
        from, to = month_range(on)
        in_range(realized, from, to)
      end

      # id: da categoria ou do cadastro, quando houver (para abrir a lista).
      def row(name, total, count, id = nil)
        { name: name, total_cents: total.to_i, count: count.to_i, id: id }
      end
    end
  end
end
