# Dinheiro que de fato entrou. Único por pagamento do Mercado Pago: a mesma
# notificação repetida nunca estende o plano duas vezes.
class BillingPayment < ApplicationRecord
  belongs_to :workspace
  belongs_to :subscription
  belongs_to :plan

  enum :status, { approved: "approved", refunded: "refunded" }

  validates :mp_payment_id, presence: true, uniqueness: true
end
