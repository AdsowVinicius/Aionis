# Dono do Aionis: quem pode abrir o painel em /admin. Ninguém nasce admin —
# só a tarefa `bin/rails admin:grant EMAIL=...` liga.
class AddAdminToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :admin, :boolean, null: false, default: false
  end
end
