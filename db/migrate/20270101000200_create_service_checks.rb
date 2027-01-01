# Última conferência de cada serviço externo (o WhatsApp e a IA respondem?).
class CreateServiceChecks < ActiveRecord::Migration[8.1]
  def change
    create_table :service_checks do |t|
      t.string :name, null: false
      t.boolean :ok, null: false, default: false
      t.string :detail
      t.datetime :checked_at, null: false
    end
    add_index :service_checks, :name, unique: true
  end
end
