# frozen_string_literal: true

# Numéro donné par le visiteur avec son accord SMS, par le lien de sa visite (NOT-07, revue dc94be0 LOW) : gardé pour
# CETTE participation, chiffré ; le profil du carnet (visitors.phone) n'est plus modifié par un lien.
class AddSmsPhoneToVisitVisitors < ActiveRecord::Migration[8.1]
  def change
    add_column :visit_visitors, :sms_phone, :text
  end
end
