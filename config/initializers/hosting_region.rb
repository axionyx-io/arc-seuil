# frozen_string_literal: true

# RGPD-06 : en production, un stockage objet hors Suisse et UE refuse le démarrage (Seuil::HostingRegion).
Rails.application.config.after_initialize do
  Seuil::HostingRegion.check!(ENV) if Rails.env.production?
end
