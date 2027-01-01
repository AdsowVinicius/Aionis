class Consent < ApplicationRecord
  belongs_to :workspace
  has_many :bank_accounts, dependent: :destroy

  enum :status, {
    pending:         "pending",         # cliente ainda não terminou de conectar
    active:          "active",
    waiting_user:    "waiting_user",    # banco pede código (MFA) ou aprovação no app
    login_error:     "login_error",     # senha ou autorização recusada
    expired:         "expired",         # consentimento venceu
    consent_revoked: "consent_revoked", # cliente cancelou o compartilhamento no banco
    revoked:         "revoked"          # desconectado no Aionis e apagado no provedor
  }

  NEEDS_RECONNECT = %w[waiting_user login_error expired consent_revoked].freeze
  # Vence em breve: avisa antes de parar de atualizar.
  EXPIRY_NOTICE = 15.days

  validates :provider, presence: true

  scope :usable, -> { where(status: "active") }
  # Existe no provedor (e custa dinheiro) até ser desconectada.
  scope :connected, -> { where.not(status: "revoked").where.not(external_id: nil) }

  def connected? = !revoked? && external_id.present?

  def past_expiry?(now = Time.current) = expires_at.present? && expires_at <= now

  def needs_reconnect?
    connected? && (NEEDS_RECONNECT.include?(status) || past_expiry?)
  end

  def expiring_soon?(now = Time.current)
    active? && expires_at.present? && expires_at > now && expires_at <= now + EXPIRY_NOTICE
  end

  def institution_name = metadata["institution"].presence
end
