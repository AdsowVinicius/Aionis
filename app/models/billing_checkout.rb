# Intenção de compra: o que o cliente pediu para pagar, antes de o dinheiro cair.
class BillingCheckout < ApplicationRecord
  METHODS = %w[card pix].freeze

  belongs_to :workspace
  belongs_to :subscription
  belongs_to :plan

  enum :status, { pending: "pending", approved: "approved", failed: "failed", closed: "closed" }

  validates :payment_method, inclusion: { in: METHODS }
  validates :amount_cents, numericality: { greater_than: 0 }

  # Referência enviada ao Mercado Pago (sem dado pessoal).
  def reference = "chk-#{id}"

  def self.find_by_reference(reference)
    id = reference.to_s[/\Achk-(\d+)\z/, 1]
    id && find_by(id: id)
  end
end
