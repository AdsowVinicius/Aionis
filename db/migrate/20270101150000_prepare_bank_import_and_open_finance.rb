class PrepareBankImportAndOpenFinance < ActiveRecord::Migration[8.1]
  def up
    # Conta importada de OFX não tem consentimento.
    change_column_null :bank_accounts, :consent_id, true
    add_column :bank_accounts, :source, :string, null: false, default: "open_finance"
    add_column :bank_accounts, :bank_code, :string
    # Identificação da conta no arquivo OFX (vale mesmo depois de a API assumir a conta).
    add_column :bank_accounts, :ofx_ref, :string
    add_index :bank_accounts, [ :workspace_id, :ofx_ref ], unique: true, where: "ofx_ref IS NOT NULL"
    add_index :bank_accounts, [ :workspace_id, :external_id ], unique: true,
              where: "consent_id IS NULL", name: "index_bank_accounts_imported_unique"

    # Uma movimentação pode ser vista pelo arquivo OFX e pela API: uma chave de cada.
    add_column :bank_transactions, :ofx_key, :string
    add_column :bank_transactions, :api_key, :string
    execute "UPDATE bank_transactions SET api_key = external_id"
    add_index :bank_transactions, [ :bank_account_id, :ofx_key ], unique: true, where: "ofx_key IS NOT NULL"
    add_index :bank_transactions, [ :bank_account_id, :api_key ], unique: true, where: "api_key IS NOT NULL"

    # Uma conexão do provedor pertence a um espaço só.
    remove_index :consents, [ :provider, :external_id ]
    add_index :consents, [ :provider, :external_id ], unique: true, where: "external_id IS NOT NULL"

    # Notificações já recebidas do provedor (não processar duas vezes).
    create_table :open_finance_events do |t|
      t.string :provider, null: false
      t.string :event_id, null: false
      t.string :kind, null: false
      t.jsonb :payload, null: false, default: {}
      t.datetime :processed_at
      t.timestamps
    end
    add_index :open_finance_events, [ :provider, :event_id ], unique: true
    add_index :open_finance_events, :created_at
  end

  def down
    drop_table :open_finance_events
    remove_index :consents, [ :provider, :external_id ]
    add_index :consents, [ :provider, :external_id ]
    remove_index :bank_transactions, [ :bank_account_id, :api_key ]
    remove_index :bank_transactions, [ :bank_account_id, :ofx_key ]
    remove_column :bank_transactions, :api_key
    remove_column :bank_transactions, :ofx_key
    remove_index :bank_accounts, name: "index_bank_accounts_imported_unique"
    execute "DELETE FROM bank_accounts WHERE consent_id IS NULL"
    remove_index :bank_accounts, [ :workspace_id, :ofx_ref ]
    remove_column :bank_accounts, :ofx_ref
    remove_column :bank_accounts, :bank_code
    remove_column :bank_accounts, :source
    change_column_null :bank_accounts, :consent_id, false
  end
end
