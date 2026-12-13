# frozen_string_literal: true

# Part « journeys » de la publication de la tablette (V2-14, ADR-0032 ; contrat du jumeau et de la publication §2) :
# déclarée à chaque rechargement du code (Journey::Part est chargé par Zeitwerk, jamais pendant l'initialisation).
Rails.application.config.to_prepare { KioskPublication.register(:journeys, Journey::Part) }
