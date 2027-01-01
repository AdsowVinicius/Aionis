# Documentos já confirmados ficavam como "em revisão" para sempre.
class CloseReviewedDocuments < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      UPDATE documents SET status = 'processed'
      WHERE status = 'review' AND EXISTS (
        SELECT 1 FROM financial_transactions ft
        WHERE ft.document_id = documents.id AND ft.workspace_id = documents.workspace_id AND ft.status = 'confirmed')
    SQL
  end

  def down = nil
end
