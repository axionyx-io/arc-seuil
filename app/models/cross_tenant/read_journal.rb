# frozen_string_literal: true

module CrossTenant
  # Journal des lectures inter-entités des écrans relus en direct (ADM-10, SECU-06, ordre d'Axionyx
  # du 28/11, lot C). Registre, « Sur site », liste d'urgence et statistiques d'un site partagé se relisent toutes les
  # 5 s (signal Action Cable ou interrogation) : un `cross_tenant.read` par relecture noyait le Journal (une ligne toutes
  # les 4 s environ) et cachait les vrais événements.
  #
  # Règle 4 (docs/developpement.md) gardée : une lecture réelle qui inclut une autre entité est TOUJOURS couverte par une ligne du
  # journal. Une ligne vaut pour la même lecture répétée pendant WINDOW, c'est-à-dire :
  # - même compte et même session (un autre poste, une reconnexion : nouvelle ligne) ;
  # - même écran (scope) et même sujet (site, ou entité pour les statistiques sans site) ;
  # - même périmètre : mêmes entités lues, et mêmes précisions (`detail` : jour du registre, période des statistiques,
  #   évacuation en cours) ; une entité de plus ou de moins, un autre jour : nouvelle ligne.
  # Passé WINDOW, la lecture suivante est de nouveau écrite. La ligne le dit elle-même (`window_min`, `session`), sans
  # nom ni donnée personnelle. La décision se prend sur le journal lui-même (dernières lignes de ce compte), jamais sur un
  # cache qui pourrait survivre à une transaction annulée : une ligne absente du journal n'éteint jamais la suivante.
  # Deux relectures simultanées peuvent écrire deux lignes : jamais zéro.
  # Hors session de back-office (tâche, API, rapport ponctuel), chaque lecture est écrite comme avant.
  module ReadJournal
    WINDOW = 15.minutes
    ACTION = "cross_tenant.read"
    # Écrans qui lisent entre entités (liste fermée : libellés FR/DE/EN du Journal, Seuil::AuditCatalog).
    SCOPES = %w[emergency presence site_registry statistics].freeze

    module_function

    def record(subject:, tenants:, scope:, detail: {}, tenant: ActsAsTenant.current_tenant, actor: Current.actor, session: Current.session)
      raise ArgumentError, "écran de lecture inter-entités inconnu : #{scope}" unless SCOPES.include?(scope)

      after = { "tenants" => tenants, "scope" => scope }.merge(detail.compact.transform_keys(&:to_s))
      return Seuil::Audit.record(ACTION, actor: actor, tenant: tenant, subject: subject, after: after) unless session && actor.is_a?(User) && tenant

      after = after.merge("session" => session.id, "window_min" => (WINDOW / 60).to_i)
      return if covered?(subject, after, tenant, actor)

      Seuil::Audit.record(ACTION, actor: actor, tenant: tenant, subject: subject, after: after)
    end

    # Une ligne identique de ce compte, sur ce sujet, écrite il y a moins de WINDOW (quelques lignes au plus : le
    # dédoublonnage les garde rares).
    def covered?(subject, after, tenant, actor)
      ActsAsTenant.with_tenant(tenant) do
        AuditEvent.where(action: ACTION, actor_type: actor.class.polymorphic_name, actor_id: actor.id,
                         subject_type: subject.class.polymorphic_name, subject_id: subject.id)
                  .where(occurred_at: WINDOW.ago..).order(id: :desc).limit(50).any? { |event| event.after_data == after }
      end
    end
  end
end
