# Consumo do plano. Só se acrescenta: excluir o documento ou o canal não apaga
# o que já foi lido ou respondido.
class BillingUsageEvent < ApplicationRecord
  KINDS = %w[documents messages].freeze

  belongs_to :workspace

  validates :kind, inclusion: { in: KINDS }

  # Quem paga é decidido na hora do uso, e não muda depois.
  before_create { self.billed_workspace_id ||= Aionis::Billing::Allowance.payer_id(workspace) }

  def self.record!(workspace_id, kind) = create!(workspace_id: workspace_id, kind: kind.to_s)
end
