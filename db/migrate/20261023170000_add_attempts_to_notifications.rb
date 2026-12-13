# frozen_string_literal: true

# Suivi des envois (INT-03) : nombre de tentatives de remise, affiché dans l'écran « Envois » de l'administrateur.
class AddAttemptsToNotifications < ActiveRecord::Migration[8.1]
  def change
    add_column :notifications, :attempts, :integer, null: false, default: 0, after: :status
  end
end
