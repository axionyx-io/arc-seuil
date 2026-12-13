# frozen_string_literal: true

# Données de démonstration (environnement de développement et recette) : deux sociétés fictives,
# Acme SA et Globex SA, qui partagent un hall d'accueil. Idempotent : relançable sans doublon.
# Aucune donnée réelle (CDC §10.3).
# Jamais dans la base de test : la suite part d'une base vide (`db:prepare` appelle les seeds en créant une base).
if Rails.env.test?
  puts "Seeds ignorées en environnement test"
  return
end

# Ancre de la chaîne d'audit globale, créée hors concurrence (contre-G5 SECU-06) : en production aussi.
AuditAnchor.ensure_global!

# Jamais de données fictives en production (revue e37ceca, MEDIUM : db:prepare sur une base neuve exécute les seeds),
# sauf démonstration de vente (SEUIL_DEMO_MODE=1) ou vitrine (SEUIL_SHOWCASE=1). Une installation réelle part de
# seuil:install (docs/installation.md).
if Rails.env.production? && ENV["SEUIL_DEMO_MODE"] != "1" && ENV["SEUIL_SHOWCASE"] != "1"
  puts "Seeds de démonstration ignorées en production (installation réelle : bin/rails seuil:install)"
  return
end

require_relative "seeds/demo"

Seuil::Seeds::Demo.new.run
