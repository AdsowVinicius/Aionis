class Category < ApplicationRecord
  include Auditable

  # workspace_id pode ser nil = categoria global do sistema
  belongs_to :workspace, optional: true
  belongs_to :parent, class_name: "Category", optional: true, foreign_key: :parent_id
  has_many :subcategories, class_name: "Category", foreign_key: :parent_id, dependent: :destroy
  has_many :financial_transactions, dependent: :nullify

  enum :kind, { income: "income", expense: "expense", transfer: "transfer" }

  enum :cost_type, {
    fixed: "fixed",
    variable: "variable",
    semi_variable: "semi_variable",
    one_time: "one_time"
  }, prefix: :cost

  enum :essentiality, {
    essential: "essential",
    operational_important: "operational_important",
    non_essential: "non_essential",
    superfluous: "superfluous",
    review: "review"
  }, prefix: :essentiality

  validates :name, :kind, presence: true
  # Pai de outro workspace apagaria esta categoria junto (dependent: :destroy).
  validate :parent_allowed_for_workspace,
           if: -> { parent_id.present? && (parent_id_changed? || workspace_id_changed?) }

  scope :global,         -> { where(workspace_id: nil) }
  scope :system_default, -> { where(is_system_default: true) }
  scope :for_workspace,  ->(workspace) { where(workspace: workspace).or(global) }

  private

  def parent_allowed_for_workspace
    return if Category.where(id: parent_id, workspace_id: [ workspace_id, nil ]).exists?

    errors.add(:parent, "não pertence a este workspace")
  end
end
