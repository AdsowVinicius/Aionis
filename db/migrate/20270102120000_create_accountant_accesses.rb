class CreateAccountantAccesses < ActiveRecord::Migration[8.1]
  def change
    create_table :accountant_accesses do |t|
      t.references :workspace, null: false, foreign_key: true, index: false
      t.references :user, foreign_key: true
      t.string :email, null: false
      t.datetime :expires_at, null: false
      t.datetime :accepted_at
      t.datetime :approved_at
      t.datetime :last_seen_at
      t.timestamps
    end

    add_index :accountant_accesses, [ :workspace_id, :email ], unique: true
    add_index :accountant_accesses, [ :workspace_id, :user_id ], unique: true, where: "user_id IS NOT NULL"
  end
end
