# frozen_string_literal: true

# Connexion unique (INT-09, G5 LOW-6, revue 0ddf6fc LOW-7) : un délai de retrait des rôles SSO hors 7..365 jours (ou
# illisible) est remplacé par 30, un délai de grâce des domaines hors 1..60 par 7 ; l'exploitant en est averti au
# démarrage, dans le journal JSON (aucune donnée personnelle).
Rails.application.config.after_initialize { Authentication::SsoUrls.warn_if_invalid! }
