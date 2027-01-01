class ServiceCheck < ApplicationRecord
  NAMES = %w[whatsapp ai].freeze

  validates :name, inclusion: { in: NAMES }, uniqueness: true

  # Só é "fora do ar" quando uma conferência falhou; sem conferência, vale.
  def self.live?(name) = where(name: name.to_s, ok: false).none?
end
