# Geometria dos gráficos do painel (SVG feito no servidor) e textos de apoio.
module ChartsHelper
  # Cores validadas para daltonismo e contraste sobre branco.
  CATEGORY_COLORS = %w[#0E8261 #2563EB #D97706 #7C3AED #0891B2 #BE185D].freeze
  OTHERS_COLOR = "#94A3B8"

  # Estado: nunca só a cor, sempre com ícone e texto junto.
  STATUS = {
    "good"    => { color: "#0E8261", soft: "bg-[#E8F4EF] text-[#0B6E52]", label: "Bom",
                   icon: "M9 12.75L11.25 15 15 9.75M21 12a9 9 0 11-18 0 9 9 0 0118 0z" },
    "warning" => { color: "#B45309", soft: "bg-[#FAF1DD] text-[#92400E]", label: "Atenção",
                   icon: "M12 9v3.75m-9.303 3.376c-.866 1.5.217 3.374 1.948 3.374h14.71c1.73 0 2.813-1.874 1.948-3.374L13.949 3.378c-.866-1.5-3.032-1.5-3.898 0L2.697 16.126zM12 15.75h.007v.008H12v-.008z" },
    "bad"     => { color: "#BE123C", soft: "bg-[#FBEBEE] text-[#9F1239]", label: "Ruim",
                   icon: "M9.75 9.75l4.5 4.5m0-4.5l-4.5 4.5M21 12a9 9 0 11-18 0 9 9 0 0118 0z" }
  }.freeze

  ESSENTIALITY = {
    "essential"             => [ "Essencial", "#0E8261" ],
    "operational_important" => [ "Importante para o negócio", "#2563EB" ],
    "non_essential"         => [ "Não essencial", "#D97706" ],
    "superfluous"           => [ "Supérfluo", "#BE185D" ],
    "review"                => [ "A revisar", OTHERS_COLOR ]
  }.freeze

  def chart_status(key) = STATUS.fetch(key.to_s, STATUS["warning"])

  def status_icon(status, css: "w-4 h-4")
    tag.svg(tag.path(d: chart_status(status)[:icon], "stroke-linecap": "round", "stroke-linejoin": "round"),
            viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": "1.8",
            class: css, "aria-hidden": true)
  end

  # Quanto a nota subiria resolvendo o que está atrasado (dos dois lados).
  def score_after_late_fixed(health)
    gain = health.factors.select { |f| %i[bills clients].include?(f[:key]) }.sum { |f| f[:max] - f[:points] }
    [ health.score + gain, 100 ].min if gain.positive?
  end

  # "2026-07" -> "jul/26"
  def month_year(label)
    year, month = label.to_s.split("-")
    "#{month_short(label)}/#{year.to_s[-2, 2]}"
  end

  # Ponto do velocímetro: 0 fica à esquerda, 100 à direita.
  def gauge_point(value, radius, cx: 120, cy: 118)
    angle = Math::PI * (1 - value.to_f.clamp(0, 100) / 100)
    [ (cx + radius * Math.cos(angle)).round(2), (cy - radius * Math.sin(angle)).round(2) ]
  end

  def gauge_arc(from, to, radius)
    x1, y1 = gauge_point(from, radius)
    x2, y2 = gauge_point(to, radius)
    "M #{x1} #{y1} A #{radius} #{radius} 0 0 1 #{x2} #{y2}"
  end

  # Escala "redonda" para o eixo: 1, 2, 2,5 ou 5 vezes uma potência de 10.
  def nice_ceiling(value)
    return 1 if value <= 0

    power = 10**Math.log10(value).floor
    [ 1, 2, 2.5, 5, 10 ].map { |m| m * power }.find { |candidate| candidate >= value }.to_i
  end

  # "12 mil", "1,5 mil", "800" — rótulo de eixo, em reais.
  def axis_brl(cents)
    reais = cents / 100.0
    return reais.round.to_s if reais.abs < 1000

    "#{number_with_precision(reais / 1000, precision: 1, strip_insignificant_zeros: true, separator: ',')} mil"
  end

  # Fatias do donut: até cinco categorias e o resto em "Outras".
  def donut_slices(rows, total_cents)
    top = Array(rows).first(5).each_with_index.map do |row, i|
      { name: row[:name], cents: row[:total_cents].to_i, color: CATEGORY_COLORS[i], id: row[:id] }
    end
    rest = total_cents.to_i - top.sum { |s| s[:cents] }
    top << { name: "Outras", cents: rest, color: OTHERS_COLOR } if rest.positive?
    top
  end

  def donut_background(slices)
    total = slices.sum { |s| s[:cents] }
    return "conic-gradient(#EFEDE6 0% 100%)" if total.zero?

    from = 0.0
    stops = slices.map do |slice|
      to = from + slice[:cents] * 100.0 / total
      # Um fio branco separa as fatias.
      stop = "#{slice[:color]} #{from.round(2)}% #{[ to - 0.6, from ].max.round(2)}%, #fff #{[ to - 0.6, from ].max.round(2)}% #{to.round(2)}%"
      from = to
      stop
    end
    "conic-gradient(#{stops.join(', ')})"
  end

  # Cor de uma célula do mapa: vermelho no prejuízo, verde no lucro, mais forte
  # quanto maior o valor.
  def heat_cell(balance_cents, scale_cents)
    return [ "#F1F5F9", "#475569" ] if balance_cents.nil?

    strength = scale_cents.positive? ? balance_cents.abs.fdiv(scale_cents) : 0
    return [ "#EEF0F3", "#334155" ] if strength < 0.05

    steps = balance_cents.negative? ? [ "#FBD5DD", "#F08CA0", "#BE123C" ] : [ "#CDEDE1", "#7FD0B4", "#0E8261" ]
    index = strength < 0.34 ? 0 : strength < 0.67 ? 1 : 2
    [ steps[index], index == 2 ? "#FFFFFF" : "#0E1B2C" ]
  end
end
