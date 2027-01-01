# Consumo do plano em registro próprio: apagar documento ou canal não devolve cota.
class CreateBillingUsageEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :billing_usage_events do |t|
      t.references :workspace, null: false, foreign_key: true, index: false
      t.string   :kind, null: false
      t.datetime :created_at, null: false
      t.index %i[workspace_id kind created_at]
    end
  end
end
