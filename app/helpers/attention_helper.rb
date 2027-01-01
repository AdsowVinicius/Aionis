# "Precisa da sua atenção": junta os alertas do painel numa lista só, cada um
# levando à área dele já filtrada.
module AttentionHelper
  Item = Struct.new(:severity, :title, :message, :path, keyword_init: true)

  ATTENTION_ORDER = { "critical" => 0, "warning" => 1, "info" => 2 }.freeze
  # Alertas da central que o painel já mostra por outro texto.
  SHOWN_BY_INSIGHT = { overdue_payables: "overdue_payables", overdue_receivables: "overdue_receivables" }.freeze

  def attention_items(insights, alerts)
    items = insights.map do |insight|
      Item.new(severity: insight[:severity], title: insight[:title], message: insight[:message], path: insight_link_path(insight))
    end

    shown = insights.map { |i| i[:kind] }
    alerts.all.each do |alert|
      next if shown.include?(SHOWN_BY_INSIGHT[alert.kind])

      message = alert.amount_cents.positive? ? "#{alert.description} · #{format_brl(alert.amount_cents)}" : alert.description
      items << Item.new(severity: alert.severity.to_s, title: alert.title, message: message,
                        path: alert_link_path(alert, current_workspace))
    end

    items.sort_by.with_index { |item, index| [ ATTENTION_ORDER.fetch(item.severity, 3), index ] }
  end

  def insight_link_path(insight)
    ws = current_workspace
    data = insight[:data] || {}
    case insight[:kind]
    when "overdue_payables" then workspace_payables_path(ws, filter: "overdue")
    when "overdue_receivables" then workspace_receivables_path(ws, filter: "overdue")
    when "negative_month_balance" then workspace_financial_transactions_path(ws, foco: "month_deficit")
    when "high_superfluous" then workspace_financial_transactions_path(ws, foco: "cut_month")
    when "category_growth" then workspace_financial_transactions_path(ws, foco: "category_growth", category_id: data[:category_id])
    when "client_concentration"
      return workspace_dashboard_path(ws, aba: "pessoas") unless data[:counterparty_id]

      workspace_financial_transactions_path(ws, foco: "client", counterparty_id: data[:counterparty_id])
    when "year_growth" then workspace_dashboard_path(ws, aba: "graficos", periodo: 36)
    when "healthy_savings" then workspace_dashboard_path(ws, aba: "graficos")
    else workspace_dashboard_path(ws, aba: "saude")
    end
  end
end
