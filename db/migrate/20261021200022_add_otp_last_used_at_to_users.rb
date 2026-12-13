# frozen_string_literal: true

# Anti-rejeu TOTP : un code accepté ne l'est plus dans sa fenêtre de validité (SECU-03).
class AddOtpLastUsedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :otp_last_used_at, :datetime
  end
end
