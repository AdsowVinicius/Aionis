# frozen_string_literal: true

module Aionis
  module Analytics
    # Gera insights de saúde financeira a partir das métricas. `build` retorna os
    # insights calculados (para exibir no dashboard, sem persistir); `generate!`
    # persiste como registros Insight (idempotente por kind + dia).
    class InsightGenerator < Base
      def build
        kpis = Kpis.new(workspace, on: on).call
        ess  = EssentialityBreakdown.new(workspace, on: on, period: :month).call
        burn = BurnRate.new(workspace, on: on).call
        hs   = HealthScore.new(workspace, on: on).call

        insights = []

        if kpis.balance_cents.negative?
          insights << item("negative_month_balance", "critical", "Saldo do mês negativo",
                           "Suas despesas superaram as receitas neste mês.",
                           balance_cents: kpis.balance_cents)
        end

        if ess.superfluous_ratio >= 25
          insights << item("high_superfluous", "warning", "Gastos supérfluos altos",
                           "#{ess.superfluous_ratio}% das despesas são supérfluas ou não essenciais.",
                           ratio: ess.superfluous_ratio)
        end

        if kpis.overdue_payables_count.positive?
          insights << item("overdue_payables", "warning", "Contas vencidas",
                           "Você tem #{kpis.overdue_payables_count} conta(s) a pagar vencida(s): #{overdue_list(:payables)}.",
                           count: kpis.overdue_payables_count)
        end

        if kpis.overdue_receivables_count.positive?
          insights << item("overdue_receivables", "warning", "Cliente atrasado",
                           "Dinheiro seu que ainda não entrou: #{overdue_list(:receivables)}.",
                           count: kpis.overdue_receivables_count)
        end

        if burn.runway_months && burn.runway_months < 3
          insights << item("short_runway", "critical", "Fôlego de caixa curto",
                           "No ritmo atual de gastos, seu caixa dura cerca de #{burn.runway_months} meses.",
                           runway_months: burn.runway_months)
        end

        if kpis.savings_rate >= 20
          insights << item("healthy_savings", "info", "Boa taxa de poupança",
                           "Você guardou #{kpis.savings_rate.round}% da receita neste mês.",
                           savings_rate: kpis.savings_rate)
        end

        if hs.band == "critical"
          insights << item("low_health", "critical", "Saúde financeira crítica",
                           "Seu score de saúde financeira está em #{hs.score}/100.",
                           score: hs.score)
        end

        insights.concat([ client_concentration, category_growth, yearly_growth ].compact)
        insights.sort_by { |i| SEVERITY_ORDER.fetch(i[:severity]) }
      end

      # Persiste os insights atuais (um por kind por dia).
      def generate!
        build.map do |data|
          insight = workspace.insights.find_or_initialize_by(kind: data[:kind], generated_on: on)
          insight.assign_attributes(
            severity: data[:severity], title: data[:title],
            message: data[:message], data: data[:data], status: "active"
          )
          insight.save!
          insight
        end
      end

      private

      SEVERITY_ORDER = { "critical" => 0, "warning" => 1, "info" => 2 }.freeze

      def overdue_list(kind)
        scope = workspace.financial_transactions.public_send(kind).overdue
        list = scope.order(:due_on).limit(2)
                    .map { |t| "#{t.description} (#{money(t.remaining_cents)}, há #{(on - t.due_on).to_i} dias)" }.join(" e ")
        others = scope.count - 2
        others.positive? ? "#{list} e mais #{others}" : list
      end

      # Um cliente só respondendo por boa parte da receita é um risco.
      def client_concentration
        from = on.prev_year
        total = sum_cents(in_range(incomes, from, on))
        top = Rankings.new(workspace, on: on, from: from, limit: 1).top_clients.first
        return unless top && total.positive?

        share = pct(top[:total_cents], total)
        return if share < 25

        item("client_concentration", "warning", "Receita concentrada",
             "#{top[:name]} é #{share.round}% do que entrou em 12 meses. Se esse cliente parar, o caixa sente.",
             share: share, counterparty_id: top[:id])
      end

      # A categoria que mais subiu: últimos 3 meses contra os 3 anteriores.
      def category_growth
        this_month = on.beginning_of_month
        sums = lambda do |from, to|
          in_range(expenses, from, to).joins(:category).group("categories.id", "categories.name").sum(FinancialTransaction::CASH_CENTS)
        end
        recent = sums.(this_month << 3, this_month - 1)
        before = sums.(this_month << 6, (this_month << 3) - 1)

        (id, name), increase = recent.filter_map { |n, v| [ n, v - before[n] ] if before[n].to_i.positive? && v >= before[n] * 1.25 }
                               .max_by(&:last)
        return unless name && increase >= 50_000

        item("category_growth", "warning", "Despesa subindo",
             "#{name} subiu #{money(increase)} nos últimos 3 meses contra os 3 anteriores.",
             increase_cents: increase.to_i, category_id: id)
      end

      # Receita dos 12 meses fechados contra os 12 anteriores.
      def yearly_growth
        this_month = on.beginning_of_month
        recent = sum_cents(in_range(incomes, this_month << 12, this_month - 1))
        before = sum_cents(in_range(incomes, this_month << 24, (this_month << 12) - 1))
        return unless before.positive? && recent.positive?

        change = pct(recent - before, before).round
        return if change.abs < 5

        item("year_growth", "info", change.positive? ? "Seu negócio está crescendo" : "Sua receita caiu",
             "Nos últimos 12 meses entrou #{change.abs}% #{change.positive? ? 'a mais' : 'a menos'} que nos 12 anteriores.", change: change)
      end

      def money(cents)
        ActiveSupport::NumberHelper.number_to_currency(cents / 100.0, unit: "R$ ", separator: ",", delimiter: ".", precision: 2)
      end

      def item(kind, severity, title, message, **data)
        { kind: kind, severity: severity, title: title, message: message, data: data }
      end
    end
  end
end
