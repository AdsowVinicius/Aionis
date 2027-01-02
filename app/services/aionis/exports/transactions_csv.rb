# frozen_string_literal: true

module Aionis
  module Exports
    # Lançamentos do workspace em CSV que o Excel em português abre direto
    # (";" como separador, BOM UTF-8).
    class TransactionsCsv
      HEADER = [ "Data", "Tipo", "Descrição", "Valor (R$)", "Situação", "Categoria",
                 "Fornecedor/cliente", "CPF/CNPJ", "Origem" ].freeze
      # Colunas que só aparecem quando algum lançamento tem o valor.
      REPORTED = {
        "reported_ibs_cents"              => "IBS (R$) - informado no documento",
        "reported_cbs_cents"              => "CBS (R$) - informado no documento",
        "reported_total_with_taxes_cents" => "Total com IBS/CBS (R$) - informado no documento"
      }.freeze
      # Só quando há conta paga em parte ou por valor menor.
      PAYMENT  = [ "Pago/recebido (R$)", "Diferença (R$)" ].freeze
      KINDS    = { "income" => "Receita", "expense" => "Despesa" }.freeze
      ORIGINS  = { "manual" => "Manual", "document" => "Documento", "import" => "Importação" }.freeze
      STATUSES = { "pending" => "Pendente", "classified" => "Classificado", "confirmed" => "Confirmado", "cancelled" => "Cancelado" }.freeze

      # Para o contador: quando vence e quando o dinheiro andou.
      DATES    = [ "Vencimento", "Pago/recebido em" ].freeze

      def self.call(transactions, dates: false)
        transactions = transactions.to_a
        reported = REPORTED.select { |attr, _| transactions.any? { |t| t[attr] } }
        partial  = transactions.any?(&:paid_cents)
        rows = transactions.map do |t|
          [ t.transacted_on&.strftime("%d/%m/%Y"), KINDS.fetch(t.kind, t.kind), t.description,
            money(t.amount_cents.to_i), STATUSES.fetch(t.status, t.status),
            t.category&.name, t.counterparty&.name || t.counterparty_name_snapshot,
            t.counterparty&.tax_id || t.counterparty_tax_id_snapshot, ORIGINS.fetch(t.origin, t.origin),
            *reported.keys.map { |attr| money(t[attr]) },
            *([ money(t.paid_cents), (money(t.difference_cents) if t.difference_cents.positive?) ] if partial),
            *([ t.due_on&.strftime("%d/%m/%Y"), t.settled_on&.strftime("%d/%m/%Y") ] if dates) ]
        end
        header = HEADER + reported.values + (partial ? PAYMENT : []) + (dates ? DATES : [])
        "\uFEFF" + [ header, *rows ].map { |row| row.map { |v| cell(v) }.join(";") }.join("\r\n") + "\r\n"
      end

      # Vazio continua vazio: sem valor não vira "0,00".
      def self.money(cents)
        format("%.2f", cents / 100.0).tr(".", ",") if cents
      end

      # Texto que começa com = + - @ viraria fórmula na planilha de quem abrir.
      def self.cell(value)
        text = value.to_s
        text = "'#{text}" if text.match?(/\A\s*[=+\-@\t\r]/)
        %("#{text.gsub('"', '""')}")
      end
    end
  end
end
