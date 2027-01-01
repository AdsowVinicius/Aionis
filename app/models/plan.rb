class Plan < ApplicationRecord
  # Na ordem do menor para o maior.
  SEGMENTS = %w[cpf mei empresa].freeze

  has_many :subscriptions, dependent: :restrict_with_error

  enum :status, { active: "active", coming_soon: "coming_soon", archived: "archived" }

  scope :for_sale, -> { active.where(self_service: true).order(:monthly_price_cents) }

  validates :name, :slug, :status, presence: true
  validates :slug, uniqueness: true
  validates :monthly_price_cents, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :setup_fee_cents, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  # Quem é de um perfil compra o plano dele ou de um perfil maior: uma empresa
  # não assina o plano de pessoa física.
  def available_to?(kind)
    segment.blank? || SEGMENTS.index(segment).to_i >= SEGMENTS.index(kind.to_s).to_i
  end

  def monthly_price_brl
    monthly_price_cents / 100.0
  end

  def setup_fee_brl
    (setup_fee_cents || 0) / 100.0
  end
end
