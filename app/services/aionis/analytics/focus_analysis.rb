# frozen_string_literal: true

module Aionis
  module Analytics
    # A análise que aparece no topo da lista quando a pessoa chega por um aviso:
    # o que ela está vendo, os números e o que fazer. A lista é filtrada pela
    # mesma regra que a análise usa (`scope`), para os dois baterem.
    class FocusAnalysis < Base
      Result = Struct.new(:key, :title, :headline, :facts, :advice, :tone, :numbers, keyword_init: true)

      BILLS = %i[overdue_payables upcoming_payables overdue_receivables upcoming_receivables].freeze
      # Os que filtram a tela de Lançamentos (?foco=).
      TRANSACTIONS = %i[no_category no_counterparty pending cut cut_month category_growth month_deficit client].freeze

      # Os que filtram a tela de Documentos (?status=).
      DOCUMENTS = %i[review_documents pending_documents failed_documents].freeze
      ALL = (BILLS + TRANSACTIONS + DOCUMENTS).freeze

      def initialize(workspace, key, on: Date.current, category_id: nil, counterparty_id: nil)
        super(workspace, on: on)
        @key = key.to_sym
        @category_id = category_id.presence
        @counterparty_id = counterparty_id.presence
      end

      def scope
        case @key
        when :overdue_payables     then workspace.financial_transactions.payables.overdue
        when :upcoming_payables    then workspace.financial_transactions.payables.upcoming
        when :overdue_receivables  then workspace.financial_transactions.receivables.overdue
        when :upcoming_receivables then workspace.financial_transactions.receivables.upcoming
        when :no_category          then settled_or_plain.where(category_id: nil)
        when :no_counterparty      then settled_or_plain.where(counterparty_id: nil)
        when :pending              then active.where(status: "pending")
        when :cut                  then cuttable(on.beginning_of_month << 3)
        when :cut_month            then cuttable(on.beginning_of_month)
        when :category_growth      then in_range(expenses, on.beginning_of_month << 3, on.beginning_of_month - 1).where(category_id: @category_id)
        when :month_deficit        then in_range(expenses, *month_range(on))
        when :client               then in_range(incomes, on.prev_year, on).where(counterparty_id: @counterparty_id)
        when :review_documents     then workspace.documents.where(status: "review")
        when :pending_documents    then workspace.documents.where(status: "pending")
        when :failed_documents     then workspace.documents.where(status: "failed")
        else workspace.financial_transactions.none
        end
      end

      def call = send(:"#{@key}_result")

      private

      # --- Contas -------------------------------------------------------------

      def overdue_payables_result
        count, total = count_and_open
        return empty("Contas vencidas", "Nenhuma conta vencida. Continue pagando antes do vencimento.") if count.zero?

        oldest = scope.order(:due_on, :id).first
        gain = [ count * HealthScore::BILL_PENALTY, 20 ].min
        cover = cash >= total ? "Seu saldo de #{money(cash)} cobre tudo: dá para zerar hoje." :
                                "Seu saldo de #{money([ cash, 0 ].max)} não cobre tudo: pague a mais antiga e negocie prazo para as outras."

        result("Contas vencidas", "#{plural(count, 'conta vencida', 'contas vencidas')}, somando #{money(total)}.", "bad",
               facts: bill_facts(total, oldest, "Vencida há"),
               advice: [ "Comece por \"#{oldest.description}\": quanto mais tempo, mais juros e multa.", cover,
                         "Deixando tudo em dia, sua nota de saúde sobe #{gain} pontos." ],
               numbers: { "contas_vencidas" => count, "total_em_atraso" => money(total), "atraso_mais_antigo_dias" => days(oldest),
                          "saldo_em_caixa" => money(cash) })
      end

      def upcoming_payables_result
        count, total = count_and_open
        return empty("Vencem em 7 dias", "Nada vence nos próximos 7 dias.") if count.zero?

        first = scope.order(:due_on, :id).first
        cover = cash >= total ? "Seu saldo de #{money(cash)} cobre o total. Programe os pagamentos." :
                                "Faltam #{money(total - [ cash, 0 ].max)} no saldo: antecipe cobranças ou negocie a data."

        result("Vencem em 7 dias", "#{plural(count, 'conta vence', 'contas vencem')} em até 7 dias, somando #{money(total)}.", "warning",
               facts: [ [ "Total", money(total) ], [ "Próximo vencimento", I18n.l(first.due_on) ], [ "Saldo em caixa", money(cash) ] ],
               advice: [ cover, "A próxima é \"#{first.description}\"." ],
               numbers: { "contas_a_vencer" => count, "total" => money(total), "saldo_em_caixa" => money(cash) })
      end

      def overdue_receivables_result
        count, total = count_and_open
        return empty("Recebimentos atrasados", "Nenhum cliente em atraso.") if count.zero?

        oldest = scope.order(:due_on, :id).first
        open_total = workspace.financial_transactions.receivables.where.not(status: "cancelled")
                              .sum(FinancialTransaction::OPEN_CENTS).to_i
        share = pct(total, open_total).round
        gain = 15 - ((1 - (total.fdiv([ open_total, 1 ].max) / 0.30).clamp(0, 1)) * 15).round

        result("Recebimentos atrasados", "#{money(total)} seus ainda não entraram (#{plural(count, 'recebimento', 'recebimentos')}).", "bad",
               facts: bill_facts(total, oldest, "Atrasado há"),
               advice: [ "Cobre hoje \"#{oldest.description}\", o atraso mais antigo. Mande o valor e a forma de pagar.",
                         "Se o cliente não consegue tudo, combine parcelas com data.",
                         "Isso é #{share}% do que você tem a receber; recebendo, sua nota sobe #{gain} pontos." ],
               numbers: { "recebimentos_atrasados" => count, "total_atrasado" => money(total), "atraso_mais_antigo_dias" => days(oldest),
                          "parte_do_a_receber_pct" => share })
      end

      def upcoming_receivables_result
        count, total = count_and_open
        return empty("A receber em 7 dias", "Nada a receber nos próximos 7 dias.") if count.zero?

        first = scope.order(:due_on, :id).first
        result("A receber em 7 dias", "#{money(total)} previstos em até 7 dias (#{plural(count, 'recebimento', 'recebimentos')}).", "info",
               facts: [ [ "Total", money(total) ], [ "Próximo", I18n.l(first.due_on) ], [ "Saldo em caixa", money(cash) ] ],
               advice: [ "Confirme com o cliente um dia antes: é o jeito mais simples de não virar atraso.",
                         "O primeiro é \"#{first.description}\"." ],
               numbers: { "recebimentos_previstos" => count, "total" => money(total) })
      end

      # --- Lançamentos --------------------------------------------------------

      def no_category_result
        cleanup("Sem categoria", "sem categoria", "Escolha a categoria: sem ela os gráficos e a nota ficam incompletos.",
                "Crie uma regra em Regras para o Aionis classificar sozinho da próxima vez.")
      end

      def no_counterparty_result
        cleanup("Sem fornecedor ou cliente", "sem fornecedor ou cliente", "É opcional, mas ajuda a ver de quem você compra e quem te paga.",
                "Informe só o nome; o CPF/CNPJ não é obrigatório.", tone: "info")
      end

      def pending_result
        cleanup("Lançamentos pendentes", "aguardando confirmação", "Abra cada um, confira valor e categoria e confirme.",
                "Os mais antigos vêm no fim da lista.")
      end

      def cut_result = cuttable_result(on.beginning_of_month << 3, "nos últimos meses")
      def cut_month_result = cuttable_result(on.beginning_of_month, "neste mês")

      def cuttable_result(from, period)
        total = sum_cents(scope)
        return empty("Gastos que dá para cortar", "Nenhum gasto supérfluo #{period}.", "info") if total.zero?

        all = sum_cents(in_range(expenses, from, on))
        top = scope.joins(:category).group("categories.name")
                   .order(Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS}) DESC")).limit(3).sum(FinancialTransaction::CASH_CENTS)
        months = (on.year * 12 + on.month) - (from.year * 12 + from.month) + 1
        yearly = total * 12 / months / 2
        names = top.keys.join(", ")

        result("Gastos que dá para cortar", "#{money(total)} em gastos supérfluos ou não essenciais #{period}.", "warning",
               facts: [ [ "Total", money(total) ], [ "Parte das despesas", "#{pct(total, all).round}%" ],
                        [ "Maiores", names.presence || "sem categoria" ] ],
               advice: [ "Cortando metade disso, sobram cerca de #{money(yearly)} por ano.",
                         "Comece por assinaturas e compras repetidas: são as mais fáceis de parar.",
                         "Se algum for necessário para o seu trabalho, mude a importância dele no lançamento." ],
               numbers: { "gasto_cortavel" => money(total), "parte_das_despesas_pct" => pct(total, all).round,
                          "categorias" => names, "economia_anual_cortando_metade" => money(yearly) })
      end

      def category_growth_result
        category = Category.for_workspace(workspace).find_by(id: @category_id)
        recent = sum_cents(scope)
        this_month = on.beginning_of_month
        before = sum_cents(in_range(expenses, this_month << 6, (this_month << 3) - 1).where(category_id: category&.id))
        return empty("Despesa subindo", "Sem movimento nessa categoria nos últimos 3 meses.", "info") if category.nil? || recent.zero?

        biggest = scope.order(Arel.sql("#{FinancialTransaction::CASH_CENTS} DESC"), :id).first
        change = before.positive? ? pct(recent - before, before).round : 100
        result("Despesa subindo: #{category.name}",
               "#{money(recent)} nos últimos 3 meses contra #{money(before)} nos 3 anteriores.", "warning",
               facts: [ [ "Agora", money(recent) ], [ "Antes", money(before) ], [ "Variação", "#{change.positive? ? '+' : ''}#{change}%" ] ],
               advice: [ "O maior lançamento foi \"#{biggest.description}\" (#{money(biggest.paid_cents || biggest.amount_cents)}).",
                         "Veja se subiu o preço ou a quantidade: preço se renegocia, quantidade se controla." ],
               numbers: { "categoria" => category.name, "ultimos_3_meses" => money(recent), "3_meses_anteriores" => money(before),
                          "variacao_pct" => change })
      end

      def month_deficit_result
        out = sum_cents(scope)
        income = sum_cents(in_range(incomes, *month_range(on)))
        gap = out - income
        return empty("Despesas do mês", "Neste mês entrou mais do que saiu.", "info") unless gap.positive?

        top = scope.joins(:category).group("categories.name")
                   .order(Arel.sql("SUM(#{FinancialTransaction::CASH_CENTS}) DESC")).limit(1).sum(FinancialTransaction::CASH_CENTS).first
        biggest = top ? "A categoria que mais pesou foi #{top[0]}, com #{money(top[1])}." : "Classifique as despesas para ver o que mais pesou."

        result("Saldo do mês negativo", "Saíram #{money(gap)} a mais do que entrou neste mês.", "bad",
               facts: [ [ "Entrou", money(income) ], [ "Saiu", money(out) ], [ "Faltou", money(gap) ] ],
               advice: [ biggest, "Antes do fim do mês: cobre o que está em aberto e adie compras que podem esperar." ],
               numbers: { "entrou_no_mes" => money(income), "saiu_no_mes" => money(out), "faltou" => money(gap),
                          "categoria_que_mais_pesou" => top&.first })
      end

      def client_result
        client = workspace.counterparties.find_by(id: @counterparty_id)
        total = sum_cents(scope)
        return empty("Receita por cliente", "Sem recebimentos desse cliente nos últimos 12 meses.", "info") if client.nil? || total.zero?

        all = sum_cents(in_range(incomes, on.prev_year, on))
        share = pct(total, all).round
        result("Receita concentrada: #{client.name}", "#{share}% do que entrou em 12 meses vem desse cliente.",
               share >= 25 ? "warning" : "info",
               facts: [ [ "Dele em 12 meses", money(total) ], [ "Tudo que entrou", money(all) ], [ "Parte", "#{share}%" ] ],
               advice: [ "Se ele parar de comprar, o caixa sente. Busque novos clientes e evite passar de 25% em um só.",
                         "Vale combinar contrato ou pedido recorrente para ter previsibilidade." ],
               numbers: { "parte_do_maior_cliente_pct" => share, "total_12_meses" => money(all) })
      end

      # --- Documentos ---------------------------------------------------------

      def review_documents_result
        documents_result("Documentos para revisar", "esperando a sua conferência", "warning",
                         "Abra cada um, confira valor, data e categoria e confirme.", "Só depois disso ele entra nas suas contas.")
      end

      def pending_documents_result
        documents_result("Documentos na fila", "esperando leitura", "info",
                         "A leitura é automática e costuma levar poucos minutos.", "Se algum ficar parado, abra e peça para ler de novo.")
      end

      def failed_documents_result
        documents_result("Documentos com falha", "que não puderam ser lidos", "bad",
                         "Reenvie uma foto mais nítida, com boa luz e o papel inteiro.", "Se preferir, lance o valor na mão.")
      end

      def documents_result(title, label, tone, first, second)
        count = scope.count
        return empty(title, "Nenhum documento #{label}.") if count.zero?

        result(title, "#{plural(count, 'documento', 'documentos')} #{label}.", tone,
               facts: [ [ "Quantos", count.to_s ], [ "Mais antigo", I18n.l(scope.minimum(:created_at).to_date) ] ],
               advice: [ first, second ], numbers: {})
      end

      # --- Apoio --------------------------------------------------------------

      def cleanup(title, label, why, how, tone: "warning")
        count = scope.count
        return empty(title, "Nada #{label}. Tudo organizado.", "info") if count.zero?

        total = scope.sum(FinancialTransaction::CASH_CENTS).to_i
        result(title, "#{plural(count, 'lançamento', 'lançamentos')} #{label}.", tone,
               facts: [ [ "Quantos", count.to_s ], [ "Somam", money(total) ] ],
               advice: [ why, how ], numbers: { "lancamentos" => count, "situacao" => label, "total" => money(total) })
      end

      def result(title, headline, tone, facts:, advice:, numbers:)
        Result.new(key: @key, title: title, headline: headline, tone: tone, facts: facts, advice: advice.compact, numbers: numbers)
      end

      def empty(title, headline, tone = "info")
        Result.new(key: @key, title: title, headline: headline, tone: tone, facts: [], advice: [], numbers: {})
      end

      def bill_facts(total, oldest, late_label)
        biggest = scope.order(Arel.sql("#{FinancialTransaction::OPEN_CENTS} DESC"), :id).first
        [ [ "Total", money(total) ], [ late_label, "#{days(oldest)} #{days(oldest) == 1 ? 'dia' : 'dias'}" ],
          [ "Maior valor", money(biggest.remaining_cents) ] ]
      end

      def count_and_open = [ scope.count, scope.sum(FinancialTransaction::OPEN_CENTS).to_i ]

      def active
        workspace.financial_transactions.where.not(status: "cancelled").where(settlement_status: [ nil, "open", "settled" ])
      end

      def settled_or_plain = active.where(settlement_status: [ nil, "settled" ])

      def cuttable(from) = in_range(expenses, from, on).where(essentiality: %w[superfluous non_essential])

      def cash = @cash ||= sum_cents(incomes.where("#{DATE_SQL} <= ?", on)) - sum_cents(expenses.where("#{DATE_SQL} <= ?", on))

      def days(transaction) = (on - transaction.due_on).to_i

      def plural(count, one, many) = "#{count} #{count == 1 ? one : many}"

      def money(cents)
        ActiveSupport::NumberHelper.number_to_currency(cents / 100.0, unit: "R$", format: "%u %n", separator: ",", delimiter: ".", precision: 2)
      end
    end
  end
end
