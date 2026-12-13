# frozen_string_literal: true

# Bascule de la publication de la tablette (V2-18, décision Axionyx du 02/12 23h46) : chaque entité sur chaque site reçoit
# sa version n°1, figée depuis les réglages EN SERVICE (aucun changement visible le jour J). Ensuite, rien de ce que la
# tablette affiche n'agit sans publication. Idempotente : une entité qui a déjà une version n'est pas touchée.
# Migration de données (maintenance) : lit site_tenants (table sans portée) et agit dans la portée de chaque entité.
class PublishInitialKioskReleases < ActiveRecord::Migration[8.1]
  def up
    # Revue de l'essai d'assemblage (ess-m3, Axionyx 07/12 22h00) : le code d'aujourd'hui lit visitor_types.retired_at
    # (VisitorType.active, parts du parcours), colonne posée plus tard par 20261203060000. Sur une base antérieure à
    # cette colonne, la version n°1 est posée par 20261207160000 (même publish_initial!, toutes colonnes présentes).
    return unless column_exists?(:visitor_types, :retired_at)

    SiteTenant.includes(:tenant, :site).find_each { |site_tenant| KioskPublication.publish_initial!(site_tenant) }
  end

  def down
    # Les versions publiées sont immuables (triggers) : rien à défaire.
  end
end
