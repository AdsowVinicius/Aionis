class TrialPhone < ApplicationRecord
  validates :digest, :user_id, presence: true

  def self.digest_for(number)
    key = Workspace.whatsapp_key_for(number)
    key && OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "trial-phone:#{key}")
  end

  # Anota que este número já foi usado por esta pessoa. O primeiro fica.
  def self.claim!(workspace)
    digest = digest_for(workspace.whatsapp_number)
    return unless digest

    insert_all([ { digest: digest, user_id: workspace.owner_id, created_at: Time.current } ], unique_by: :digest)
  end

  def self.used_by_other?(workspace)
    digest = digest_for(workspace.whatsapp_number)
    digest.present? && where(digest: digest).where.not(user_id: workspace.owner_id).exists?
  end
end
