# frozen_string_literal: true

# Seuil V2, points 7 et 8 et décision Q7 : trois réglages d'ENTITÉ.
# - internal_install : « Installation interne : aucun lien externe » ; activé, aucun lien public nulle part (signature à
#   l'avance, page personnelle /visit/:token, Wallet, confidentialité en ligne, QR « continuer sur mon téléphone » KIO-14) ;
# - policy_presign : « Signature du règlement avant la venue » (VIS-05), activée par défaut (comportement d'avant) ;
# - wallet_pass : « Pass Wallet » (OPT-03), coupé par défaut (proposition retenue par Axionyx).
# Les deux derniers ne valent que si internal_install est coupé.
class AddExternalLinkSettingsToTenants < ActiveRecord::Migration[8.1]
  def change
    change_table :tenants, bulk: true do |t|
      t.boolean :internal_install, null: false, default: false
      t.boolean :policy_presign, null: false, default: true
      t.boolean :wallet_pass, null: false, default: false
    end
  end
end
