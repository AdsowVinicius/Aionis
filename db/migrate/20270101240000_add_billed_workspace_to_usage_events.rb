# Qual assinatura paga cada uso, gravado na hora: mudar o perfil ou o plano de um
# espaço depois não devolve limite.
class AddBilledWorkspaceToUsageEvents < ActiveRecord::Migration[8.1]
  def up
    add_column :billing_usage_events, :billed_workspace_id, :bigint
    execute "UPDATE billing_usage_events SET billed_workspace_id = workspace_id"
    change_column_null :billing_usage_events, :billed_workspace_id, false
    add_index :billing_usage_events, [ :billed_workspace_id, :kind, :created_at ], name: "idx_usage_events_billed"
  end

  def down
    remove_column :billing_usage_events, :billed_workspace_id
  end
end
