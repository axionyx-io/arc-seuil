# frozen_string_literal: true

# Liens signés du visiteur /visit/:token (VIS-05, VIS-08, VIS-13, NOT-07, SECU-09, ADR-0019) : une seule règle pour
# l'e-mail (VisitorMailer) et pour la fiche de visite du back-office (ordre d'Axionyx du 28/11,
# lot C : le lien n'existait que dans l'e-mail). Pour chaque finalité :
# - conditions (le lien n'est émis que s'il sert : règlement encore à signer, questionnaire demandé par le type, SMS
#   réellement envoyés et visite individuelle) ;
# - usages et durée (jusqu'à l'heure de la visite, ou la fin + 24 h pour la signature ; 1 h au moins) ;
# - un nouveau lien RÉVOQUE le précédent de même finalité pour ce visiteur : un seul lien vivant par finalité ;
# - chaque émission est journalisée (visit_link.issued : finalité et canal, jamais le jeton) ;
# - le jeton signé est gardé CHIFFRÉ tant que le lien sert (VisitLink#url_token), pour que la fiche de visite redonne
#   le lien en cours sans le casser ; jamais journalisé.
module VisitorLinks
  PURPOSES = %w[sign questionnaire cancel sms].freeze
  USES = { "sign" => 1, "questionnaire" => 5, "cancel" => 1, "sms" => 10 }.freeze

  module_function

  # Finalités qui ont un sens pour ce visiteur de cette visite, dans l'ordre d'affichage.
  def purposes(visit, visitor)
    PURPOSES.select { |purpose| applicable?(visit, visitor, purpose) }
  end

  # Installation interne (V2, décision Q7) : aucun lien, quelle que soit la finalité ; signature à l'avance coupée par
  # l'entité (V2 point 7) : aucun lien « sign ». Garde côté serveur, pour l'e-mail comme pour la fiche de visite.
  def applicable?(visit, visitor, purpose)
    return false unless visit.tenant.external_links?

    case purpose
    when "sign" then presign?(visit, visitor) || tasks_pending?(visit, visitor)
    when "questionnaire" then visit.visitor_type.pre_visit?
    when "cancel" then true
    when "sms"
      !visit.visitor_type.group_visit &&
        !(Seuil::Adapters.simulation_refused? && Seuil::Adapters.describe(:sms, tenant: visit.tenant)[:mode] == "simulated")
    else false
    end
  end

  # Règlement à signer à l'avance (VIS-05), seulement si l'entité garde la signature avant la venue (V2 point 7).
  def presign?(visit, visitor)
    visit.tenant.policy_presign_enabled? && published_steps(visit).include?("policy") &&
      PolicySigning.pending(visit.site.site_tenant_for(visit.tenant), visitor).any?
  end

  # Liste de tâches à confirmer par lien (VIS-11) : le même lien « sign » ; gardée quand la signature à l'avance est
  # coupée, coupée seulement en installation interne (décision 2 d'Axionyx, 19h50, M2).
  def tasks_pending?(visit, visitor)
    return false if visitor.nil? || !published_steps(visit).include?("tasks") || visit.visitor_type.task_templates.blank?

    # Lecture seule (jamais de copie du modèle ici : un GET de la fiche de visite n'écrit rien) : liste pas encore copiée =
    # tout reste à confirmer.
    tasks = visit.tasks.where(visitor: visitor)
    !tasks.exists? || tasks.where(confirmed_at: nil).exists?
  end

  # Étapes du parcours SERVI pour ce type et ce site (V2-14), jamais la colonne flow figée.
  def published_steps(visit)
    Journey::Published.for(visit.visitor_type, site_tenant: visit.site.site_tenant_for(visit.tenant)).steps
  end

  # Émet un nouveau lien (le précédent de même finalité est révoqué) ; rend [lien, jeton signé], ou nil si la finalité ne
  # s'applique pas. `channel` : « email » (VisitorMailer) ou « back_office » (fiche de visite).
  def issue!(visit, visitor, purpose, channel:, actor: Current.actor)
    return nil unless applicable?(visit, visitor, purpose)

    VisitLink.where(visit: visit, visitor: visitor, purpose: purpose, revoked_at: nil).find_each { |old| old.revoke!(reason: VisitLink::REPLACED) }
    link, token = VisitLink.issue!(visit: visit, visitor: visitor, purpose: purpose, uses: USES.fetch(purpose), ttl: ttl(visit, purpose), keep: true)
    after = { "purpose" => purpose }
    after["channel"] = channel unless channel == "email" # forme des lignes de l'e-mail inchangée
    Seuil::Audit.record("visit_link.issued", actor: actor, subject: link, after: after)
    [ link, token ]
  end

  def ttl(visit, purpose)
    until_time = purpose == "sign" ? visit.ends_at + 24.hours : visit.scheduled_at
    [ (until_time - Time.current).to_i, 1.hour.to_i ].max.seconds
  end
end
