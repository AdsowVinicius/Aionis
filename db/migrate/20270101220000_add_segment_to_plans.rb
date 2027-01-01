# Cada plano é de um perfil (cpf, mei, empresa). O antigo "Pro" vira "Empresa".
class AddSegmentToPlans < ActiveRecord::Migration[8.1]
  def up
    add_column :plans, :segment, :string
    execute "UPDATE plans SET slug = 'empresa' WHERE slug = 'pro' AND NOT EXISTS (SELECT 1 FROM plans WHERE slug = 'empresa')"
    execute "UPDATE plans SET segment = slug WHERE slug IN ('cpf', 'mei', 'empresa')"
    execute "UPDATE plans SET segment = 'empresa' WHERE slug = 'gestao'"
  end

  def down
    execute "UPDATE plans SET slug = 'pro' WHERE slug = 'empresa'"
    remove_column :plans, :segment
  end
end
