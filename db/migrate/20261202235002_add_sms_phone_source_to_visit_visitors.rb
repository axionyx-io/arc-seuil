# frozen_string_literal: true

# Contrôle du code du lot B (b1) : la source du numéro d'une visite (« kiosk » : saisi à la borne ; « link » : donné par le
# lien) est gardée avec lui, au lieu d'être déduite de l'accord (un retrait ne la change plus).
class AddSmsPhoneSourceToVisitVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_visitors, :sms_phone_source, :string, limit: 8
  end
end
