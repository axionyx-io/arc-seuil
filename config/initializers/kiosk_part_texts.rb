# frozen_string_literal: true

# Part « texts » de la publication de la tablette (V2 points 15 et 18, contrat du jumeau et de la publication §3) : textes du site,
# confidentialité, règlements en vigueur, consignes de sécurité. Déclarée au chargement du code (Zeitwerk).
Rails.application.config.to_prepare { KioskPublication.register(:texts, TextsPart) }
