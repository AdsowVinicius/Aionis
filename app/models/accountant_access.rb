# Acesso de um contador a um espaço: só leitura, por convite do dono.
#
# De propósito fora de workspace_users: quem é membro do espaço pode editá-lo.
# Como o contador não é membro, as telas de /workspaces continuam fechadas para
# ele, inclusive as que forem criadas depois. O que ele vê mora em /contador.
#
# Convite -> aceite -> liberação. O Aionis não confirma que a pessoa é dona do
# e-mail da conta, então link + e-mail certo não provam quem ela é. Por isso o
# aceite sozinho não mostra nada: o dono confere com o contador e libera.
class AccountantAccess < ApplicationRecord
  INVITE_TTL = 7.days
  # Por espaço, contando convites ainda não aceitos.
  LIMIT = 5

  belongs_to :workspace
  belongs_to :user, optional: true

  # Renovar ou aceitar muda estes valores e mata os links já enviados. O token
  # é assinado, não cifrado: dá para ler o que vai nele, então nada de e-mail.
  generates_token_for :invite do
    [ expires_at.utc.iso8601(6), accepted_at.to_i ]
  end

  normalizes :email, with: ->(email) { email.strip.downcase }

  # Só estes veem dados do espaço.
  scope :active,  -> { where.not(accepted_at: nil).where.not(approved_at: nil).where.not(user_id: nil) }
  scope :waiting, -> { where.not(accepted_at: nil).where(approved_at: nil) }

  before_validation :set_expiry, on: :create

  validates :email, presence: true
  validates :email, format: { with: URI::MailTo::EMAIL_REGEXP }, length: { maximum: 254 }, allow_blank: true
  validates :email, uniqueness: { scope: :workspace_id, message: "já foi convidado para este espaço" }
  validates :user_id, uniqueness: { scope: :workspace_id }, allow_nil: true
  validate :not_a_member, :within_limit, on: :create

  after_create  { audit("accountant_invite", "Contador convidado") }
  after_destroy { audit("accountant_revoke", "Acesso do contador removido") }

  def accepted? = accepted_at.present?
  def pending?  = !accepted? && expires_at.future?
  def expired?  = !accepted? && !expires_at.future?
  def approved? = accepted? && approved_at.present?
  def waiting?  = accepted? && approved_at.nil?

  def invite_token = generate_token_for(:invite)

  def renew!
    update!(expires_at: INVITE_TTL.from_now)
    audit("accountant_invite", "Convite do contador renovado")
  end

  # Aceita só a conta com o e-mail convidado, uma vez e dentro do prazo. Ainda
  # não abre nada: falta o dono liberar (approve!).
  def accept(account)
    with_lock do
      next false unless pending? && account.email.casecmp?(email) && !workspace.users.exists?(account.id)

      next false unless update(user: account, accepted_at: Time.current)

      audit("accountant_accept", "Contador aceitou o convite", account)
      true
    end
  end

  # Quem chama já conferiu que é o dono do espaço.
  def approve!
    with_lock do
      next false unless waiting?

      update!(approved_at: Time.current)
      audit("accountant_approve", "Acesso do contador liberado")
      true
    end
  end

  # Registra o uso na auditoria, no máximo uma vez por hora.
  def seen!
    return if last_seen_at&.after?(1.hour.ago)

    update_column(:last_seen_at, Time.current)
    audit("accountant_access", "Contador acessou o espaço", user)
  end

  # Download feito pelo contador: cada um fica registrado.
  def record_download!(what)
    audit("accountant_access", what, user)
  end

  private

  def set_expiry
    self.expires_at ||= INVITE_TTL.from_now
  end

  def not_a_member
    return if workspace.blank? || email.blank?

    errors.add(:email, "já tem acesso completo a este espaço") if workspace.users.exists?(email: email)
  end

  def within_limit
    return if workspace.blank? || workspace.accountant_accesses.where.not(id: nil).count < LIMIT

    errors.add(:base, "Cada espaço aceita até #{LIMIT} contadores. Remova um acesso para convidar outro.")
  end

  def audit(action, reason, actor = Current.user)
    AuditLog.log(action: action, origin: actor ? "user" : "system", workspace: workspace, user: actor,
                 auditable: self, reason: reason, summary: "#{reason}: #{email}")
  end
end
