# Quantos espaços (CPF, MEI, empresa) cada plano inclui. Valores em plans.yml.
class AddMaxWorkspacesToPlans < ActiveRecord::Migration[8.1]
  def change
    add_column :plans, :max_workspaces, :integer, null: false, default: 1
  end
end
