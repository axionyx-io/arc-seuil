# frozen_string_literal: true

# Accords SMS proposés à la tablette (NOT-07) : une seule règle, pour l'arrivée sans rendez-vous (KioskConfiguration,
# KioskArrival) et pour l'arrivée pré-annoncée (lot A). Décisions d'Axionyx du 02/12 (règle d'affichage, puis 21h33 :
# accord PAR USAGE, lu au moment de l'envoi) :
# - `wifi?` : case « Recevoir l'accès Wi-Fi par SMS », pour le SMS Wi-Fi de CETTE visite seulement ; proposée quand le site a
#   le Wi-Fi invité actif (GuestWifi.enabled?, sinon aucun SMS ne part : remarque R1 du 07/12), que le type remet l'accès
#   Wi-Fi ET que le champ « Téléphone » est demandé (règle d'avant) ;
# - `reminders?` : case DURABLE « Recevoir aussi les rappels de mes prochaines visites par SMS » (rappel de la veille,
#   exercices), dans toutes les installations ; l'accord durable ne s'attache qu'au numéro de la FICHE contact saisi au
#   back-office : proposée seulement pour un contact RECONNU qui a ce numéro (arrivée
#   pré-annoncée, « déjà venu »), jamais à l'arrivée sans rendez-vous (contact inconnu), jamais pour une visite de groupe.
# Le serveur applique la même règle : un accord envoyé hors règle n'est jamais enregistré.
module SmsConsentOffer
  module_function

  def wifi?(visitor_type:, site_tenant:)
    site_tenant&.site_settings&.wifi_enabled == true && visitor_type.send_wifi && phone_asked?(visitor_type)
  end

  def reminders?(visitor_type:, visitor: nil)
    return false if visitor_type.group_visit || visitor.nil? || !visitor.persisted?

    visitor.phone.present?
  end

  def phone_asked?(visitor_type) = visitor_type.form_fields.any? { |field| field.key == "phone" && !field.hidden? }
end
