# frozen_string_literal: true

# Gel PARESSEUX de la part « texts » (décision d'Axionyx du 07/12 16h30, point 18 de la V2) : au premier « Enregistrer »
# d'un texte servi aux visiteurs (textes et types de règlement du site, lieux d'attente, confidentialité, règlements,
# consignes et vidéo de sécurité) sur une entité ou un site SANS version publiée, la version n°1 est d'abord figée depuis
# ce que la tablette sert à cet instant (KioskPublication.publish_initial!, parts telles que servies : TextsPart.served_now,
# apparence « as_before »), PUIS le brouillon est enregistré : rien de non publié n'est jamais servi. Idempotent (rien si
# la version en vigueur porte déjà toutes les parts). Seuls les écrans d'administration gèlent : les seeds et la
# démonstration écrivent les modèles sans passer par ici et restent servis comme avant. Comme pour les couleurs (G,
# décision 23h46), un échec est consigné et n'empêche pas l'enregistrement (strict: false).
module PublishedTextsFreeze
  extend ActiveSupport::Concern

  private

  def freeze_served_texts!(site_tenants = current_tenant.site_tenants.includes(:site, :tenant), reason: nil)
    Array(site_tenants).each { |site_tenant| KioskPublication.publish_initial!(site_tenant, strict: false, reason: reason) }
  end
end
