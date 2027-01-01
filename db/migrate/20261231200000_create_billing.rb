# Cobrança das assinaturas do próprio Aionis (Mercado Pago). Não se confunde com
# contas a pagar/receber do cliente — por isso o prefixo billing_.
class CreateBilling < ActiveRecord::Migration[8.1]
  def change
    add_column :plans, :founder_price_cents, :integer
    add_column :plans, :self_service, :boolean, null: false, default: true

    change_table :subscriptions do |t|
      t.integer  :price_cents                       # preço contratado (travado)
      t.string   :billing_method                    # card | pix
      t.datetime :founder_until                     # preço de fundador vale até aqui
      t.string   :mp_preapproval_id
      t.datetime :canceled_at
      t.references :next_plan, foreign_key: { to_table: :plans }
      t.datetime :next_plan_at
    end
    add_index :subscriptions, :mp_preapproval_id, unique: true
    remove_index :subscriptions, :workspace_id
    add_index :subscriptions, :workspace_id, unique: true

    # Teste grátis é um por pessoa: apagar e recriar o workspace não renova.
    add_column :users, :trial_started_at, :datetime
    add_column :users, :terms_accepted_at, :datetime
    add_column :users, :terms_version, :string

    create_table :billing_checkouts do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :subscription, null: false, foreign_key: true
      t.references :plan, null: false, foreign_key: true
      t.string  :payment_method, null: false
      t.integer :amount_cents, null: false
      t.string  :status, null: false, default: "pending"
      t.string  :provider_id
      t.timestamps
    end
    add_index :billing_checkouts, :provider_id

    create_table :billing_payments do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :subscription, null: false, foreign_key: true
      t.references :plan, null: false, foreign_key: true
      t.string   :mp_payment_id, null: false
      t.integer  :amount_cents, null: false
      t.string   :status, null: false
      t.datetime :paid_at
      t.timestamps
    end
    add_index :billing_payments, :mp_payment_id, unique: true
  end
end
