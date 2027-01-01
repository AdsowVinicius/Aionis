# Um teste grátis por número de WhatsApp. Guarda só o hash do número, sem chave
# estrangeira: precisa sobreviver à exclusão da conta.
class CreateTrialPhones < ActiveRecord::Migration[8.1]
  def change
    create_table :trial_phones do |t|
      t.string :digest, null: false
      t.bigint :user_id, null: false
      t.datetime :created_at, null: false
    end
    add_index :trial_phones, :digest, unique: true
  end
end
