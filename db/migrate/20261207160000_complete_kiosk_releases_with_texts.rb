# frozen_string_literal: true

# Part « texts » de la publication (lot 3, V2 points 15 et 18 ; contrat §3, R-G4) : une version en vigueur publiée avant
# que la part soit branchée est complétée (n+1 = parts déjà figées + textes TELS QU'ILS SONT SERVIS, TextsPart.served_now),
# sans aucun changement visible ; ensuite, un texte enregistré n'atteint la tablette qu'à la publication. Idempotente
# (publish_initial! ne fait rien si la version porte déjà toutes les parts). Migration de données (maintenance) : lit
# site_tenants (table sans portée) et agit dans la portée de chaque entité.
class CompleteKioskReleasesWithTexts < ActiveRecord::Migration[8.1]
  def up
    SiteTenant.includes(:tenant, :site).find_each { |site_tenant| KioskPublication.publish_initial!(site_tenant) }
  end

  def down
    # Les versions publiées sont immuables (triggers) : rien à défaire.
  end
end
