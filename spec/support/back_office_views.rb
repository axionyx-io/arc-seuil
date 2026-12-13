# frozen_string_literal: true

# Vues du back-office contrôlées par les specs transverses (accessibilité axe-core, clavier, robot CSP) : une seule liste,
# comparée au routeur Vue (app/frontend/app/router.ts) par spec/accessibility/back_office_views_spec.rb. Un écran ajouté
# au routeur sans être ajouté ici fait échouer cette garde (trou du lot 4 : /preferences et /admin/webhooks absents).
module BackOfficeViews
  # Routes sans paramètre, et formulaires de création servis par la route « :id » (« new »).
  ALL = %w[
    / /visits /visits/new /emergency /presence /registry /visitors /preferences /audit /statistics /watchlist /admin/tenant
    /admin/notifications /admin/webhooks /admin/integrations /admin/directory /admin/roles /admin/retention
    /admin/email_templates /admin/sites /admin/sites/new /admin/site_staff /admin/policies /admin/policies/new /admin/visitor_types
    /admin/visitor_types/new /admin/api_tokens /admin/data_subjects /parcels /approvals /admin/studio
  ].freeze
  # Fiches de détail (route « :id ») : atteintes depuis leur liste, par le premier lien vers une fiche existante.
  DETAILS = { "/visits" => "#/visits/", "/admin/sites" => "#/admin/sites/", "/admin/policies" => "#/admin/policies/",
              "/admin/visitor_types" => "#/admin/visitor_types/" }.freeze
  # Routes à paramètre contrôlées par un exemple dédié (état qu'une liste ne donne pas), avec la raison.
  DEDICATED = {
    "/evacuations/:id/roll-call" => "appel nominal d'une évacuation ouverte : exemple « urgence en cours et appel nominal »",
    "/:pathMatch(.*)*" => "adresse inconnue (écran « introuvable ») : spec/system/not_found_screen_spec.rb"
  }.freeze

  module_function

  # Chemins déclarés dans router.ts (path: "…"), dans l'ordre du fichier.
  def router_paths
    Rails.root.join("app/frontend/app/router.ts").read.scan(/\bpath: "([^"]+)"/).flatten
  end
end
