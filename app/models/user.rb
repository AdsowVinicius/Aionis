class User < ApplicationRecord
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable, :lockable

  has_many :workspace_users, dependent: :destroy
  has_many :workspaces, through: :workspace_users
  has_many :owned_workspaces, class_name: "Workspace", foreign_key: :owner_id, dependent: :destroy
  # Espaços de terceiros que esta conta acompanha como contador (só leitura).
  has_many :accountant_accesses, dependent: :destroy

  validates :name, presence: true

  # Aceite dos Termos e da Política no cadastro. O formulário público sempre
  # envia o campo (o controller garante); seeds e tarefas internas não o usam.
  attr_accessor :terms_of_service

  validate :terms_must_be_accepted, on: :create, unless: -> { terms_of_service.nil? }
  before_create :record_terms_acceptance, unless: -> { terms_of_service.nil? }

  private

  def terms_must_be_accepted
    return if terms_of_service == "1"

    errors.add(:base, "Para criar a conta, aceite os Termos de Uso e a Política de Privacidade.")
  end

  def record_terms_acceptance
    self.terms_accepted_at = Time.current
    self.terms_version = Aionis::Legal.terms_version
  end
end
