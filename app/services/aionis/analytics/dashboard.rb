# frozen_string_literal: true

module Aionis
  module Analytics
    # Facade do módulo de inteligência financeira: reúne todas as métricas de um
    # workspace num único objeto para a camada de apresentação. O controller
    # apenas chama `Aionis::Analytics::Dashboard.call(workspace)` — nenhuma regra
    # de negócio no controller.
    class Dashboard < Base
      Result = Struct.new(
        :kpis, :health_score, :burn_rate, :essentiality, :cash_flow, :forecast,
        :abc_curve, :top_categories, :top_counterparties, :top_cost_centers,
        :monthly_evolution, :recent_transactions, :insights, :history, :top_clients,
        keyword_init: true
      )

      # months = janela dos gráficos (6, 12 ou 36).
      def initialize(workspace, on: Date.current, months: 12)
        super(workspace, on: on)
        @months = months
      end

      def call
        from = on.beginning_of_month << (@months - 1)
        rankings = Rankings.new(workspace, on: on, from: from, limit: 6).call

        Result.new(
          kpis:              Kpis.new(workspace, on: on).call,
          health_score:      HealthScore.new(workspace, on: on).call,
          burn_rate:         BurnRate.new(workspace, on: on).call,
          essentiality:      EssentialityBreakdown.new(workspace, on: on, from: from).call,
          cash_flow:         CashFlow.new(workspace, on: on, months: @months).call,
          forecast:          Forecast.new(workspace, on: on).call,
          abc_curve:         AbcCurve.new(workspace, on: on).call,
          top_categories:    rankings[:categories],
          top_counterparties: rankings[:counterparties],
          top_cost_centers:  rankings[:cost_centers],
          monthly_evolution: MonthlyEvolution.new(workspace, on: on, months: @months).call,
          history:           History.new(workspace, on: on).call,
          top_clients:       Rankings.new(workspace, on: on, from: from, limit: 6).top_clients,
          recent_transactions: recent_transactions,
          insights:          InsightGenerator.new(workspace, on: on).build
        )
      end

      private

      def recent_transactions
        realized
          .includes(:category, :counterparty, :document)
          .order(Arel.sql("#{DATE_SQL} DESC, financial_transactions.created_at DESC"))
          .limit(8)
      end
    end
  end
end
