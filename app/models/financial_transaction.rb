class FinancialTransaction < ApplicationRecord
  include Auditable

  belongs_to :workspace
  belongs_to :document,     optional: true
  belongs_to :counterparty, optional: true
  belongs_to :category,     optional: true

  # Conciliação bancária: apagar o lançamento devolve a movimentação do banco
  # para "sem lançamento".
  has_many :reconciliation_matches, dependent: :delete_all
  has_many :bank_transactions, dependent: nil
  before_destroy { bank_transactions.update_all(financial_transaction_id: nil, reconciliation_status: "pending") }

  enum :kind,   { income: "income", expense: "expense" }
  enum :origin, { manual: "manual", document: "document", import: "import" }
  enum :status, {
    pending:    "pending",
    classified: "classified",
    confirmed:  "confirmed",
    cancelled:  "cancelled"
  }
  # prefix: :settlement evita conflito com cancelled? do enum :status acima
  enum :settlement_status, {
    open:      "open",
    settled:   "settled",
    cancelled: "cancelled"
  }, prefix: :settlement

  # Dimensões de classificação (motor interno). Validadas apenas quando
  # presentes — nunca obrigatórias (lançamento pendente pode não ter categoria).
  COST_TYPES     = %w[fixed variable semi_variable one_time].freeze
  ESSENTIALITIES = %w[essential operational_important non_essential superfluous review].freeze
  SCOPES         = %w[personal business mixed review].freeze
  RECURRENCES    = %w[recurring occasional one_off].freeze

  # paid_cents: quanto de fato entrou ou saiu quando não é o valor inteiro — a
  # parte já paga de uma conta em aberto, ou uma baixa por valor menor (a
  # diferença fica registrada, sem calcular imposto). Vazio = o valor inteiro.
  # Somas de caixa usam CASH_CENTS e somas do que falta usam OPEN_CENTS.
  CASH_CENTS = Arel.sql("COALESCE(financial_transactions.paid_cents, financial_transactions.amount_cents)")
  OPEN_CENTS = Arel.sql("(financial_transactions.amount_cents - COALESCE(financial_transactions.paid_cents, 0))")

  # IBS/CBS como vieram no documento fiscal (só leitura, nunca calculados).
  REPORTED_TAXES = %w[reported_ibs_cents reported_cbs_cents reported_total_with_taxes_cents].freeze

  validates :kind, :description, :amount_cents, :origin, :status, presence: true
  validates :amount_cents, numericality: { greater_than: 0 }
  validates :due_on, presence: true, if: :settlement_status?
  validates :paid_cents, numericality: { greater_than: 0 }, allow_nil: true
  validate :amount_covers_payments,
           if: -> { paid_cents.present? && amount_cents.present? && (settlement_open? || settlement_settled?) }
  # Um lançamento ativo gerado por documento (ver TransactionBuilder#save_once).
  validates :source_document_id, allow_nil: true, unless: :cancelled?,
            uniqueness: { conditions: -> { where.not(status: "cancelled") },
                          message: "já tem outro lançamento ativo" }

  validates :cost_type,    inclusion: { in: COST_TYPES },     allow_blank: true
  validates :essentiality, inclusion: { in: ESSENTIALITIES }, allow_blank: true
  validates :scope,        inclusion: { in: SCOPES },         allow_blank: true
  validates :recurrence,   inclusion: { in: RECURRENCES },    allow_blank: true

  validate :document_belongs_to_workspace,     if: -> { document_id.present? }
  validate :counterparty_belongs_to_workspace, if: -> { counterparty_id.present? }
  validate :category_allowed_for_workspace,    if: -> { category_id.present? }

  # Deixou de ser conta ("já pago ou recebido"): vale o valor inteiro.
  before_save { self.paid_cents = nil if settlement_status.nil? }
  before_save :copy_reported_taxes, if: :will_save_change_to_document_id?
  after_save :close_document_review, if: -> { confirmed? && (saved_change_to_status? || saved_change_to_document_id?) }

  # Dinheiro que de fato entrou ou saiu: não cancelado, sem conta em aberto (a não
  # ser a parte já paga dela) e, se veio da leitura de um documento, já confirmado.
  scope :cash, -> {
    where.not(status: "cancelled")
         .where("financial_transactions.settlement_status IS NULL " \
                "OR financial_transactions.settlement_status = 'settled' " \
                "OR (financial_transactions.settlement_status = 'open' AND financial_transactions.paid_cents > 0)")
         .where.not(origin: "document", status: "pending")
  }
  # Lançamentos realizados (sem settlement_status ou já liquidados)
  scope :realized,   -> { where(settlement_status: [nil, "settled"]) }
  # Contas a pagar (despesas abertas/programadas)
  scope :payables,   -> { where(kind: "expense", settlement_status: "open") }
  # Contas a receber (receitas abertas/programadas)
  scope :receivables, -> { where(kind: "income", settlement_status: "open") }
  # Vencidas: abertas com due_on < hoje
  scope :overdue,    -> { where(settlement_status: "open").where("due_on < ?", Date.current) }
  # Vencem em breve: abertas com due_on entre hoje e +7 dias
  scope :upcoming,   -> { where(settlement_status: "open").where(due_on: Date.current..7.days.from_now.to_date) }

  def amount_brl
    (amount_cents || 0) / 100.0
  end

  # Aceita "120", "120,50", "120.50", "1.200,50"
  def amount_brl=(value)
    return if value.blank?
    sanitized = value.to_s.gsub(/[^\d.,]/, "").strip
    sanitized = if sanitized.include?(",")
                  sanitized.gsub(".", "").gsub(",", ".")
    else
                  sanitized
    end
    self.amount_cents = BigDecimal(sanitized).mult(100, 10).to_i
  rescue ArgumentError, TypeError
    nil
  end

  # Computado em runtime — não persiste em banco
  def overdue?
    settlement_open? && due_on.present? && due_on < Date.current
  end

  # Aplica uma sugestão do motor de classificação. Por padrão só preenche
  # campos ainda vazios (respeita escolhas do usuário); sempre registra a
  # confiança, a origem e os motivos da classificação.
  def apply_classification(suggestion, only_blank: true)
    assign = ->(attr, value) {
      return if value.blank?
      return if only_blank && self[attr].present?
      self[attr] = value
    }

    assign.call(:category_id,  suggestion.category_id)
    assign.call(:cost_type,    suggestion.cost_type)
    assign.call(:essentiality, suggestion.essentiality)
    assign.call(:scope,        suggestion.scope)
    assign.call(:recurrence,   suggestion.recurrence)
    assign.call(:cost_center,  suggestion.cost_center)

    self.classification_confidence = suggestion.confidence
    self.classification_source     = suggestion.source
    self.classification_reasons    = suggestion.reasons
    self
  end

  # O que ainda falta pagar ou receber de uma conta em aberto.
  def remaining_cents = amount_cents.to_i - paid_cents.to_i

  def partially_paid? = settlement_open? && paid_cents.to_i.positive?

  # Quanto faltou numa conta encerrada por valor menor.
  def difference_cents = settlement_settled? && paid_cents ? amount_cents - paid_cents : 0

  # Liquida a conta inteira: marca settled, registra data, confirma o lançamento.
  # Se havia partes pagas pelo extrato, o restante é dado como pago por fora.
  def settle!
    transaction do
      reconciliation_matches.where.not(applied_cents: nil).update_all(applied_cents: nil)
      self.paid_cents = nil
      settle_on(Date.current)
    end
  end

  # Encerra a conta com o que já entrou; o resto fica registrado como diferença.
  def settle_with_difference!
    last_payment = reconciliation_matches.where.not(applied_cents: nil)
                                         .joins(:bank_transaction).maximum("bank_transactions.posted_on")
    settle_on(last_payment || Date.current)
  end

  private

  def settle_on(date)
    self.settlement_status = "settled"
    self.settled_on        = date
    self.status            = "confirmed"
    self.transacted_on   ||= Date.current
    save!
  end

  def amount_covers_payments
    return if settlement_open? ? amount_cents > paid_cents : amount_cents >= paid_cents

    errors.add(:base, "O valor não pode ser menor que o que já foi #{income? ? 'recebido' : 'pago'}.")
  end

  # Conferido e confirmado: o documento deixa de aparecer como pendente.
  def close_document_review
    return unless document_id

    Document.where(id: document_id, workspace_id: workspace_id, status: "review")
            .update_all(status: "processed", updated_at: Time.current)
  end

  # Os valores acompanham o vínculo com o documento. Só um lançamento por
  # documento os leva, para parcelas não contarem o mesmo imposto duas vezes.
  def copy_reported_taxes
    data = {}
    if document_id && !reported_taxes_on_another_transaction?
      document = Document.find_by(id: document_id, workspace_id: workspace_id)
      data = document&.latest_extraction&.suggested_transaction_data || {}
    end
    REPORTED_TAXES.each { |attr| self[attr] = data[attr] }
  end

  def reported_taxes_on_another_transaction?
    FinancialTransaction.where(workspace_id: workspace_id, document_id: document_id)
                        .where.not(id: id).where.not(status: "cancelled")
                        .pluck(*REPORTED_TAXES).flatten.any?
  end

  def document_belongs_to_workspace
    return if workspace_id.blank?
    unless Document.where(id: document_id, workspace_id: workspace_id).exists?
      errors.add(:document, "não pertence a este workspace")
    end
  end

  def counterparty_belongs_to_workspace
    return if workspace_id.blank?
    unless Counterparty.where(id: counterparty_id, workspace_id: workspace_id).exists?
      errors.add(:counterparty, "não pertence a este workspace")
    end
  end

  def category_allowed_for_workspace
    return if workspace_id.blank?
    unless Category.where(id: category_id).where("workspace_id IS NULL OR workspace_id = ?", workspace_id).exists?
      errors.add(:category, "não pertence a este workspace")
    end
  end
end
