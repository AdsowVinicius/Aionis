class BankAccount < ApplicationRecord
  belongs_to :workspace
  # Conta importada de arquivo OFX não tem consentimento.
  belongs_to :consent, optional: true
  has_many :bank_transactions, dependent: :destroy

  KINDS = %w[checking savings credit other].freeze
  SOURCES = %w[open_finance ofx].freeze

  validates :external_id, presence: true,
            uniqueness: { scope: [ :workspace_id, :consent_id ] }
  validates :kind, inclusion: { in: KINDS }, allow_blank: true
  validates :source, inclusion: { in: SOURCES }

  def balance_brl
    (balance_cents || 0) / 100.0
  end

  def credit_card? = kind == "credit"
end
