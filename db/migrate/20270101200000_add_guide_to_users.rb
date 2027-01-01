class AddGuideToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :guide_seen_at, :datetime
    add_column :users, :first_steps_hidden_at, :datetime
  end
end
