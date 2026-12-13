# frozen_string_literal: true

# Part « appearance » figée AVANT les fichiers figés de F (socle G : sans « assets ») : la tablette servait le logo et le
# fond de la FICHE en direct, sans « Publier » (point 18 ; revue Axionyx de d89f56db, 08/12). Sur les bases déjà passées
# par 20261207160000 (démo comprise), la version en vigueur est complétée : n+1 = parts déjà figées + fichiers servis à cet
# instant (aucun changement visible), rattachés à la version. Idempotente (publish_initial! ne fait rien si la version porte
# déjà toutes les parts et ses fichiers). Migration de données (maintenance) : lit site_tenants (table sans portée) et agit
# dans la portée de chaque entité.
class CompleteKioskReleasesWithAssets < ActiveRecord::Migration[8.1]
  def up
    SiteTenant.includes(:tenant, :site).find_each { |site_tenant| KioskPublication.publish_initial!(site_tenant) }
  end

  def down
    # Les versions publiées sont immuables (triggers) : rien à défaire.
  end
end
