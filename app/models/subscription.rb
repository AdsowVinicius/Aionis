class Subscription < ApplicationRecord
  # Folga para a cobrança do cartão confirmar depois do vencimento.
  GRACE = 3.days

  belongs_to :workspace
  belongs_to :plan
  belongs_to :next_plan, class_name: "Plan", optional: true
  has_many :billing_checkouts, dependent: :delete_all
  has_many :billing_payments, dependent: :delete_all

  enum :status, {
    trial: "trial",
    active: "active",
    past_due: "past_due",
    canceled: "canceled",
    expired: "expired"
  }

  validates :status, presence: true

  # Cancelou ou trocou de plano: confere se as conexões bancárias podem continuar.
  after_commit :review_bank_connections, on: [ :create, :update ],
               if: -> { (previous_changes.keys & %w[status plan_id next_plan_id next_plan_at ends_at]).any? }

  def active_or_trial?
    trial? || active?
  end

  # Pode usar o que custa dinheiro (leitura de documento, IA, WhatsApp)?
  # Calculado pelas datas: não depende de nenhuma tarefa agendada.
  # ends_at = fim do período pago.
  def access?(now = Time.current)
    case status
    when "trial"              then trial_ends_at.present? && now < trial_ends_at
    when "active", "past_due" then ends_at.present? && now < ends_at + grace
    when "canceled"           then ends_at.present? && now < ends_at
    else false
    end
  end

  # A folga é só para quem paga: cartão autorizado sem cobrança aprovada não ganha
  # dias, e assinar de novo depois de uma recusa também não.
  def grace
    return GRACE if billing_payments.approved.where("paid_at > ?", ends_at - 50.days).exists?
    # Primeira cobrança marcada para o fim do teste (que é um só por pessoa).
    return GRACE if active? && trial_ends_at && (ends_at - trial_ends_at).abs < 60

    0.seconds
  end

  # Troca para um plano menor vale só a partir do fim do período já pago.
  def effective_plan
    next_plan && next_plan_at && Time.current >= next_plan_at ? next_plan : plan
  end

  # Troca agendada que já chegou vira o plano atual.
  def settle_plan(at = Time.current)
    return unless next_plan && next_plan_at && next_plan_at <= at

    assign_attributes(plan: next_plan, next_plan: nil, next_plan_at: nil)
  end

  def trial_days_left
    return 0 unless trial? && trial_ends_at

    [ ((trial_ends_at - Time.current) / 1.day).ceil, 0 ].max
  end

  # Já pagou e o período pago ainda não acabou.
  # Tempo de cortesia nunca conta como pago, mesmo em conta que já pagou antes.
  def paid_period? = !courtesy? && ends_at.present? && ends_at.future? && billing_payments.approved.exists?

  def card? = billing_method == "card" && mp_preapproval_id.present?

  # Liberado pelo dono do Aionis, sem cobrança (Aionis::Billing::Courtesy).
  def courtesy? = billing_method == "courtesy"

  private

  def review_bank_connections
    return unless Consent.connected.where(workspace_id: workspace_id).exists?

    Aionis::OpenFinance::EnforcePlanJob.perform_later(workspace_id)
  end
end
