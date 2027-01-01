class AddReportedTaxesToFinancialTransactions < ActiveRecord::Migration[8.1]
  # IBS/CBS como vieram no documento fiscal. Vazio quando o documento não informa.
  def change
    add_column :financial_transactions, :reported_ibs_cents, :bigint
    add_column :financial_transactions, :reported_cbs_cents, :bigint
    add_column :financial_transactions, :reported_total_with_taxes_cents, :bigint
  end
end
