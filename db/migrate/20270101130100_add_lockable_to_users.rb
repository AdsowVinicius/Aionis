# Bloqueio de conta por tentativas erradas de senha (Devise :lockable).
# Desbloqueio só por tempo: não há unlock_token.
class AddLockableToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :failed_attempts, :integer, default: 0, null: false
    add_column :users, :locked_at, :datetime
  end
end
