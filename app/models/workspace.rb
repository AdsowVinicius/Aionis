class Workspace < ApplicationRecord
  belongs_to :owner, class_name: "User", foreign_key: :owner_id
  has_many :workspace_users, dependent: :destroy
  has_many :users, through: :workspace_users
  has_many :accountant_accesses, dependent: :delete_all
  # Pagamentos antes da assinatura: têm FK para ela.
  has_many :billing_payments, dependent: :delete_all
  has_many :billing_checkouts, dependent: :delete_all
  has_many :billing_usage_events, dependent: :delete_all
  has_one :subscription, dependent: :destroy
  # Antes de categories/counterparties: category_rules tem FK para workspaces.
  has_many :category_rules, dependent: :destroy
  has_many :categories, dependent: :destroy
  has_many :counterparties, dependent: :destroy
  has_many :documents, dependent: :destroy
  has_many :document_extractions, dependent: :destroy
  has_many :financial_transactions, dependent: :destroy
  has_many :workspace_channels, dependent: :destroy
  has_many :incoming_messages, dependent: :destroy
  has_many :outgoing_messages, dependent: :destroy
  has_many :consents, dependent: :destroy
  has_many :bank_accounts, dependent: :destroy
  has_many :bank_transactions, dependent: :destroy
  has_many :reconciliation_matches, dependent: :destroy
  # Guardam prompts e respostas com dados do cliente: saem junto com o workspace.
  has_many :ai_interactions, dependent: :delete_all
  has_many :kpi_snapshots, dependent: :destroy
  has_many :insights, dependent: :destroy
  has_many :workspace_memories, dependent: :destroy
  has_many :agent_messages, dependent: :destroy

  enum :kind, { cpf: "cpf", mei: "mei", empresa: "empresa" }
  enum :status, { active: "active", suspended: "suspended", trial: "trial" }

  validates :name, :kind, presence: true
  # tax_id NUNCA obrigatório
  validates :tax_id, cpf_cnpj: true, allow_blank: true
  # Número de WhatsApp que identifica o remetente no número global do Aionis.
  # Opcional. Só identifica alguém depois de VERIFICADO (posse comprovada);
  # digitar o número no portal não basta, senão qualquer conta o sequestraria.
  VERIFICATION_TTL = 30.minutes

  before_validation :normalize_whatsapp_number
  before_validation :reset_whatsapp_verification
  after_create :add_owner_as_member
  # prepend: roda antes de as compras e a assinatura serem apagadas.
  before_destroy :stop_billing, prepend: true
  # Apagar um espaço incluído no plano não devolve o que ele já gastou.
  before_destroy :keep_shared_usage, prepend: true
  # Nenhum banco pode seguir compartilhando dados de um espaço apagado.
  before_destroy :disconnect_banks, prepend: true
  # LGPD (Política de Privacidade §9): a auditoria vive enquanto os dados vivem.
  after_destroy { AuditLog.where(workspace_id: id).delete_all }

  # Celular brasileiro: 55 + DDD + 9 dígitos (com o "9") ou 8 (sem).
  BR_MOBILE_WITH_9    = /\A55(\d{2})9(\d{8})\z/
  BR_MOBILE_WITHOUT_9 = /\A55(\d{2})(\d{8})\z/

  # Mesmos formatos SEM o DDI, que é como o brasileiro digita no portal
  # ("(12) 99604-9308"). DDD nunca tem zero, e celular sempre começa com 9 —
  # é o que evita confundir um número estrangeiro de 11 dígitos com um BR.
  BR_LOCAL_WITH_9    = /\A([1-9][1-9])9(\d{8})\z/
  BR_LOCAL_WITHOUT_9 = /\A([1-9][1-9])(\d{8})\z/

  # Formas equivalentes do mesmo número. A Meta entrega o wa_id de celulares
  # brasileiros ora COM, ora SEM o "9" adicional (depende de quando a linha foi
  # registrada no WhatsApp) — e não é o mesmo formato que o cliente digita no
  # portal. Guardamos um número só, mas aceitamos as duas formas ao identificar
  # o remetente; sem isso o bot ignora silenciosamente quem escreve.
  def self.whatsapp_number_variants(number)
    digits = number.to_s.gsub(/\D/, "").presence
    return [] if digits.blank?

    variants = [ digits ]
    if (m = digits.match(BR_MOBILE_WITH_9))
      variants << "55#{m[1]}#{m[2]}"
    elsif (m = digits.match(BR_MOBILE_WITHOUT_9))
      variants << "55#{m[1]}9#{m[2]}"
    end
    variants.uniq
  end

  # Identidade do número: sem o 9º dígito, para as duas formas colidirem.
  def self.whatsapp_key_for(number)
    digits = number.to_s.gsub(/\D/, "").presence
    return nil if digits.blank?

    (m = digits.match(BR_MOBILE_WITH_9)) ? "55#{m[1]}#{m[2]}" : digits
  end

  # Acha o workspace do remetente (tolera o 9º dígito). Só números verificados.
  def self.find_by_whatsapp_number(number)
    key = whatsapp_key_for(number)
    return nil if key.blank?

    where(whatsapp_key: key).where.not(whatsapp_verified_at: nil).first
  end

  # Forma canônica: só dígitos e SEMPRE com DDI, que é como a Meta entrega o
  # remetente no webhook (wa_id "5512996049308"). Sem isso, quem cadastra no
  # formato brasileiro comum — "(12) 99604-9308" — vira "12996049308", nunca
  # casa com o wa_id e é descartado em silêncio pelo InboundProcessor (nem
  # IncomingMessage é gravada). É a falha mais cara possível: o cliente só vê
  # o bot não responder.
  #
  # Números que já têm DDI (12–13 dígitos) e os que não parecem brasileiros
  # passam intactos — só normalizamos o que reconhecemos como BR local.
  def self.canonical_whatsapp_number(number)
    digits = number.to_s.gsub(/\D/, "").presence
    return nil if digits.blank?

    digits.match?(BR_LOCAL_WITH_9) || digits.match?(BR_LOCAL_WITHOUT_9) ? "55#{digits}" : digits
  end

  def whatsapp_verified? = whatsapp_verified_at.present?

  def whatsapp_code_active?
    whatsapp_verification_code.present? && whatsapp_verification_sent_at&.after?(VERIFICATION_TTL.ago)
  end

  # Novo código para quem ainda não confirmou o número.
  def issue_whatsapp_code!
    return if whatsapp_number.blank? || whatsapp_verified?

    assign_new_whatsapp_code
    save!
  end

  private

  # Trocar o número derruba a verificação e gera um código novo.
  def reset_whatsapp_verification
    key = self.class.whatsapp_key_for(whatsapp_number)
    return if key == whatsapp_key

    self.whatsapp_key = key
    # Grava NULL mesmo que o objeto em memória já esteja nil: uma confirmação
    # simultânea no banco não pode valer para o número novo.
    unless will_save_change_to_whatsapp_verified_at?
      self.whatsapp_verified_at = nil
      whatsapp_verified_at_will_change!
    end

    if key.blank? || whatsapp_verified?
      self.whatsapp_verification_code = self.whatsapp_verification_sent_at = nil
    else
      assign_new_whatsapp_code
    end
  end

  def assign_new_whatsapp_code
    self.whatsapp_verification_code    = format("%06d", SecureRandom.random_number(1_000_000))
    self.whatsapp_verification_sent_at = Time.current
  end

  def normalize_whatsapp_number
    return if whatsapp_number.blank?

    self.whatsapp_number = self.class.canonical_whatsapp_number(whatsapp_number)
  end

  def keep_shared_usage
    billing_usage_events.where.not(billed_workspace_id: id)
                        .where(billed_workspace_id: Workspace.select(:id))
                        .update_all("workspace_id = billed_workspace_id")
  end

  def stop_billing
    return if Aionis::Billing::Teardown.call(self)

    errors.add(:base, "Não foi possível cancelar a cobrança no Mercado Pago. Tente de novo em alguns minutos.")
    throw :abort
  end

  def disconnect_banks
    return if Aionis::OpenFinance::Enforcer.disconnect_all(self)

    errors.add(:base, "Não foi possível desconectar os bancos agora. Tente de novo em alguns minutos.")
    throw :abort
  end

  def add_owner_as_member
    workspace_users.find_or_create_by(user: owner) { |wu| wu.role = "owner" }
  end
end
