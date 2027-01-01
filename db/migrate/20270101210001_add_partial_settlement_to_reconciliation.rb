# Baixa com valor menor que o da nota (retenção, split payment) e em partes.
class AddPartialSettlementToReconciliation < ActiveRecord::Migration[8.1]
  def change
    # Quanto de fato entrou ou saiu. Vazio = o valor inteiro (ou nada, se em aberto).
    add_column :financial_transactions, :paid_cents, :bigint
    # Quanto este movimento do banco pagou da conta.
    add_column :reconciliation_matches, :applied_cents, :bigint

    # As baixas já dadas pelo extrato passam a poder ser desfeitas como as novas.
    reversible do |dir|
      dir.up do
        execute <<~SQL
          UPDATE reconciliation_matches AS m SET applied_cents = t.amount_cents
          FROM bank_transactions AS t
          WHERE t.id = m.bank_transaction_id AND m.status = 'confirmed'
            AND m.reasons @> '["deu baixa na conta em aberto"]'::jsonb
        SQL
      end
    end
  end
end
