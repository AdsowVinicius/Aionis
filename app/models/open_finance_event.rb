# Notificação recebida do provedor de Open Finance. O par (provider, event_id)
# é único: a mesma notificação entregue duas vezes é processada uma vez só.
class OpenFinanceEvent < ApplicationRecord
  KEEP_FOR = 30.days

  validates :provider, :event_id, :kind, presence: true

  def self.register(provider:, event_id:, kind:, payload:)
    find_or_create_by!(provider: provider, event_id: event_id) do |event|
      event.kind = kind
      event.payload = payload
    end
  rescue ActiveRecord::RecordNotUnique
    find_by!(provider: provider, event_id: event_id)
  end

  def self.purge_old! = where(created_at: ..KEEP_FOR.ago).delete_all

  def processed? = processed_at.present?
end
