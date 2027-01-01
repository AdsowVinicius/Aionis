# frozen_string_literal: true

module Aionis
  module Analytics
    # Nota de saúde financeira (0..100) em cinco partes que dá para explicar.
    # Cada parte diz quantos pontos fez, por quê e o que fazer para melhorar.
    class HealthScore < Base
      Result = Struct.new(:score, :band, :factors, :metrics, keyword_init: true)

      # Metas de cada parte.
      TARGET_MARGIN  = 0.20 # sobrar 20% do que entra
      TARGET_RESERVE = 3.0  # meses de despesa guardados
      BILL_PENALTY   = 7    # pontos por conta vencida

      def call
        # Sem movimento nenhum não há o que avaliar: nem "crítico", nem nota.
        if realized.none? && workspace.financial_transactions.payables.overdue.none?
          return Result.new(score: nil, band: "no_data", factors: [], metrics: {})
        end

        factors = [ margin_factor, reserve_factor, bills_factor, clients_factor, waste_factor ]
        score = factors.sum { |f| f[:points] }.clamp(0, 100)
        Result.new(score: score, band: band(score), factors: factors, metrics: metrics)
      end

      private

      # --- Partes da nota ----------------------------------------------------

      def margin_factor
        income, expense = window_income, window_expense
        if income.zero?
          return factor(:margin, "Sobra do que entra", 0, 25, "Nos últimos meses houve despesa e nenhuma receita.",
                        "Registre as receitas para a nota refletir o seu caixa.") if expense.positive?

          return factor(:margin, "Sobra do que entra", 8, 25, "Ainda não há movimento suficiente nos últimos meses.",
                        "Registre receitas e despesas do mês.")
        end

        margin = (income - expense).fdiv(income)
        points = ((margin + 0.10) / (TARGET_MARGIN + 0.10)).clamp(0, 1) * 25
        reason =
          if margin.negative?
            "Nos últimos meses saíram #{money(expense - income)} a mais do que entrou."
          else
            "De cada R$ 100 que entraram, sobraram R$ #{(margin * 100).round}."
          end
        action = margin >= TARGET_MARGIN ? "Muito bom. Mantenha pelo menos R$ 20 de cada R$ 100." : "Meta: sobrar R$ 20 de cada R$ 100. Comece pela maior despesa#{biggest_expense_hint}."
        factor(:margin, "Sobra do que entra", points, 25, reason, action)
      end

      def reserve_factor
        months = reserve_months
        if months.nil?
          return factor(:reserve, "Reserva de caixa", cash.positive? ? 25 : 0, 25,
                        cash.positive? ? "Há saldo e ainda não há despesas para comparar." : "Não há saldo guardado.",
                        "Meta: guardar o equivalente a 3 meses de despesas.")
        end

        points = (months / TARGET_RESERVE).clamp(0, 1) * 25
        reason = months.positive? ? "O saldo paga #{decimal(months)} #{months < 2 ? 'mês' : 'meses'} de despesas." : "O saldo acumulado está zerado ou negativo."
        action =
          if months >= TARGET_RESERVE
            "Reserva boa. O que passar de 3 meses pode virar investimento no negócio."
          else
            "Meta: 3 meses. Faltam #{money((avg_monthly_expense * TARGET_RESERVE).round - [ cash, 0 ].max)}."
          end
        factor(:reserve, "Reserva de caixa", points, 25, reason, action)
      end

      def bills_factor
        scope = workspace.financial_transactions.payables.overdue
        count = scope.count
        return factor(:bills, "Contas em dia", 20, 20, "Nenhuma conta vencida.", "Continue pagando antes do vencimento.") if count.zero?

        oldest = scope.order(:due_on).first
        factor(:bills, "Contas em dia", [ 20 - count * BILL_PENALTY, 0 ].max, 20,
               "#{count} #{count == 1 ? 'conta vencida' : 'contas vencidas'}, somando #{money(overdue_payables_cents)}.",
               "Pague ou renegocie primeiro \"#{oldest.description}\", vencida há #{days_late(oldest)}.")
      end

      def clients_factor
        late = overdue_receivables_cents
        return factor(:clients, "Clientes pagando em dia", 15, 15, "Nenhum recebimento atrasado.", "Cobre um dia antes do vencimento.") if late.zero?

        ratio = late.fdiv(open_receivables_cents)
        points = (1 - (ratio / 0.30).clamp(0, 1)) * 15
        oldest = workspace.financial_transactions.receivables.overdue.order(:due_on).first
        factor(:clients, "Clientes pagando em dia", points, 15,
               "#{money(late)} a receber já passou do vencimento.",
               "Cobre \"#{oldest.description}\", atrasado há #{days_late(oldest)}.")
      end

      def waste_factor
        ratio = waste_ratio
        points = (1 - ((ratio - 0.05) / 0.25).clamp(0, 1)) * 15
        reason = "#{(ratio * 100).round}% das despesas são gastos que dá para cortar."
        action = ratio <= 0.05 ? "Bom controle. Revise de vez em quando as assinaturas." : "Reveja os lançamentos marcados como supérfluos ou não essenciais."
        factor(:waste, "Gastos que dá para cortar", points, 15, reason, action)
      end

      # --- Números usados nas partes e nos termômetros -----------------------

      def metrics
        {
          income_cents: window_income,
          expense_cents: window_expense,
          spent_pct: window_income.positive? ? pct(window_expense, window_income) : nil,
          reserve_months: reserve_months,
          cash_cents: cash,
          avg_expense_cents: avg_monthly_expense,
          overdue_payables_cents: overdue_payables_cents,
          overdue_receivables_cents: overdue_receivables_cents,
          open_receivables_cents: open_receivables_cents,
          late_clients_pct: pct(overdue_receivables_cents, open_receivables_cents)
        }
      end

      # Os três meses anteriores mais o mês atual: um mês sozinho (ou o dia 1º)
      # não diz nada sobre o negócio.
      def window = [ on.beginning_of_month << 3, on ]

      def window_income  = @window_income ||= sum_cents(in_range(incomes, *window))
      def window_expense = @window_expense ||= sum_cents(in_range(expenses, *window))

      def avg_monthly_expense
        @avg_monthly_expense ||= begin
          months = MonthlyEvolution.new(workspace, on: on.prev_month, months: 3).call
                                   .map { |m| m[:expense_cents] }.select(&:positive?)
          months.empty? ? sum_cents(in_range(expenses, *month_range(on))) : months.sum / months.size
        end
      end

      def cash = @cash ||= sum_cents(incomes.where("#{DATE_SQL} <= ?", on)) - sum_cents(expenses.where("#{DATE_SQL} <= ?", on))

      def reserve_months
        return if avg_monthly_expense.zero?

        ([ cash, 0 ].max.fdiv(avg_monthly_expense)).round(1)
      end

      def overdue_payables_cents
        @overdue_payables_cents ||= workspace.financial_transactions.payables.overdue.sum(FinancialTransaction::OPEN_CENTS).to_i
      end

      def overdue_receivables_cents
        @overdue_receivables_cents ||= workspace.financial_transactions.receivables.overdue.sum(FinancialTransaction::OPEN_CENTS).to_i
      end

      def open_receivables_cents
        @open_receivables_cents ||= workspace.financial_transactions.receivables.where.not(status: "cancelled")
                                             .sum(FinancialTransaction::OPEN_CENTS).to_i
      end

      def waste_ratio
        return 0.0 if window_expense.zero?

        cut = sum_cents(in_range(expenses, *window).where(essentiality: %w[superfluous non_essential]))
        cut.fdiv(window_expense)
      end

      def biggest_expense_hint
        name = in_range(expenses, *window).joins(:category).group("categories.name")
                                          .order(Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS}) DESC"))
                                          .limit(1).pluck("categories.name").first
        name ? " (#{name})" : ""
      end

      # --- Apoio --------------------------------------------------------------

      def factor(key, label, points, max, reason, action)
        points = points.round
        share = points.fdiv(max)
        status = share >= 0.8 ? "good" : share >= 0.5 ? "warning" : "bad"
        { key: key, label: label, points: points, max: max, status: status, reason: reason, action: action }
      end

      def days_late(transaction)
        days = (on - transaction.due_on).to_i
        "#{days} #{days == 1 ? 'dia' : 'dias'}"
      end

      def money(cents)
        ActiveSupport::NumberHelper.number_to_currency(cents / 100.0, unit: "R$ ", separator: ",", delimiter: ".", precision: 2)
      end

      def decimal(value) = format("%.1f", value).tr(".", ",")

      def band(score)
        return "healthy"   if score >= 75
        return "attention" if score >= 50
        "critical"
      end
    end
  end
end
