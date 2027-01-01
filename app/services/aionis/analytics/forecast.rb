# frozen_string_literal: true

module Aionis
  module Analytics
    # Previsão simples dos próximos N meses por média móvel das receitas/despesas
    # dos últimos `lookback` meses. Saldo projetado é acumulado a partir do caixa atual.
    class Forecast < Base
      def initialize(workspace, on: Date.current, months: 3, lookback: 3)
        super(workspace, on: on)
        @months   = months
        @lookback = lookback
      end

      def call
        # Só meses completos e com movimento: mês pela metade puxaria a média para baixo.
        history = MonthlyEvolution.new(workspace, on: on.prev_month, months: @lookback).call
                                  .select { |m| m[:income_cents].positive? || m[:expense_cents].positive? }
        history = MonthlyEvolution.new(workspace, on: on, months: 1).call if history.empty?
        avg_income  = average(history.map { |m| m[:income_cents] })
        avg_expense = average(history.map { |m| m[:expense_cents] })
        running     = Kpis.new(workspace, on: on).call.general_balance_cents

        (1..@months).map do |i|
          month = on.beginning_of_month + i.months
          scheduled = scheduled_in(month)
          # O que já está agendado vale quando passa da média (evita contar duas vezes).
          income  = [ avg_income, scheduled["income"].to_i ].max
          expense = [ avg_expense, scheduled["expense"].to_i ].max
          running += income - expense
          {
            label: month.strftime("%Y-%m"),
            projected_income_cents:  income,
            projected_expense_cents: expense,
            projected_balance_cents: running
          }
        end
      end

      private

      def scheduled_in(month)
        workspace.financial_transactions.where.not(status: "cancelled")
                 .where(settlement_status: "open", due_on: month..month.end_of_month)
                 .group(:kind).sum(FinancialTransaction::OPEN_CENTS)
      end

      def average(values)
        return 0 if values.empty?
        (values.sum / values.size)
      end
    end
  end
end
