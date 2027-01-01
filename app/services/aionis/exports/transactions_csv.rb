# frozen_string_literal: true

module Aionis
  module Exports
    # Lançamentos do workspace em CSV que o Excel em português abre direto
    # (";" como separador, BOM UTF-8).
    class TransactionsCsv
      HEADER = [ "Data", "Tipo", "Descrição", "Valor (R$)", "Situação", "Categoria",
                 "Fornecedor/cliente", "CPF/CNPJ", "Origem" ].freeze
      KINDS    = { "income" => "Receita", "expense" => "Despesa" }.freeze
      ORIGINS  = { "manual" => "Manual", "document" => "Documento", "import" => "Importação" }.freeze
      STATUSES = { "pending" => "Pendente", "classified" => "Classificado", "confirmed" => "Confirmado", "cancelled" => "Cancelado" }.freeze

      def self.call(transactions)
        rows = transactions.map do |t|
          [ t.transacted_on&.strftime("%d/%m/%Y"), KINDS.fetch(t.kind, t.kind), t.description,
            format("%.2f", t.amount_cents.to_i / 100.0).tr(".", ","), STATUSES.fetch(t.status, t.status),
            t.category&.name, t.counterparty&.name || t.counterparty_name_snapshot,
            t.counterparty&.tax_id || t.counterparty_tax_id_snapshot, ORIGINS.fetch(t.origin, t.origin) ]
        end
        "\uFEFF" + [ HEADER, *rows ].map { |row| row.map { |v| cell(v) }.join(";") }.join("\r\n") + "\r\n"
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
