# frozen_string_literal: true

# Ce qui trahit la liste de surveillance hors de ses écrans (G5 PC1, MEDIUM) : actions d'audit watchlist.* et
# watchlist_alert.*, e-mails d'alerte à la sécurité et leurs lignes d'envoi. Un lecteur du journal ou de l'écran
# « Envois » sans watchlist.manage ne les voit pas : sinon, croisées avec les arrivées, elles révéleraient qui figure
# sur la liste.
module WatchlistVisibility
  TEMPLATES = %w[security_mailer.watchlist_alert].freeze

  module_function

  def allowed?(context)
    context.can?(Seuil::Permissions::WATCHLIST_MANAGE)
  end

  # Événements d'audit visibles sans watchlist.manage.
  def audit_scope(scope)
    hidden_notifications = Notification.where(template: TEMPLATES).select(:id)
    # Exclusion par l'id de l'événement (jamais NULL) : un « NOT (subject_type = … AND subject_id IN …) » vaut NULL
    # pour un événement sans sujet, qui disparaissait alors du journal (contre-G5 PC1, LOW).
    hidden_events = AuditEvent.where(subject_type: "Notification", subject_id: hidden_notifications).select(:id)
    scope.where.not("action LIKE 'watchlist%'").where.not(id: hidden_events)
  end
end
