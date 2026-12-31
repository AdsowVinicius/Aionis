# Um documento gera no máximo UM lançamento automático/confirmado (ativo).
# Coluna própria, para não mexer em duplicatas que já existam: só o primeiro
# lançamento de cada documento é marcado.
class AddSourceDocumentToFinancialTransactions < ActiveRecord::Migration[8.1]
  def up
    add_column :financial_transactions, :source_document_id, :bigint

    execute <<~SQL.squish
      UPDATE financial_transactions SET source_document_id = document_id
      WHERE id IN (
        SELECT MIN(id) FROM financial_transactions
        WHERE origin = 'document' AND document_id IS NOT NULL AND status <> 'cancelled'
        GROUP BY document_id
      )
    SQL

    add_index :financial_transactions, :source_document_id, unique: true,
              where: "(status <> 'cancelled')", name: "index_financial_transactions_on_source_document"
  end

  def down
    remove_column :financial_transactions, :source_document_id
  end
end
