# frozen_string_literal: true

# Droit d'accès et d'effacement d'une personne (RGPD-04), sous la portée de l'entité courante seulement (chaque entité
# répond de ses données ; une autre entité du même bâtiment traite ses propres demandes) :
# - `export` : toutes les données de l'entité sur ce visiteur (identité, visites, passages, réponses, photo, signatures
#   (métadonnées), tâches confirmées), en un document ; la liste de surveillance n'y figure pas (restriction pour la
#   sécurité des personnes, documentée) ;
# - `erase!` : en une opération, ses participations, passages, envois, tâches et visites dont il était le seul
#   visiteur sont supprimés, puis le visiteur ; ce qui est lié à une signature est anonymisé (table en ajout seul,
#   ADR-0025 non acceptée) ; son entreprise sort des agrégats des heures d'intervenants (STA-05). Comptes journalisés (subject.erased), jamais un nom.
class DataSubject
  # Effacement refusé tant que la personne figure sur la liste d'une évacuation ouverte (URG-01, audit du 16/11) : un
  # geste humain ne la fait jamais disparaître de la liste d'urgence ; à refaire après la clôture.
  class DuringEvacuation < StandardError; end

  def initialize(visitor)
    @visitor = visitor
  end

  def export
    visits = Visit.joins(:visit_visitors).where(visit_visitors: { visitor_id: @visitor.id }).includes(:site, :host_user, :visitor_type).order(:scheduled_at)
    participations = VisitVisitor.where(visitor_id: @visitor.id).index_by(&:visit_id)
    {
      generated_at: Time.current.iso8601, tenant: ActsAsTenant.current_tenant.name,
      identity: @visitor.slice(:salutation, :first_name, :last_name, :company, :job_title, :email, :phone).merge(custom_fields: @visitor.custom_fields),
      # Accord SMS durable (rappels des visites suivantes), date de l'accord : droit d'accès (contrôle du code, m-a).
      sms_reminders_consent_at: @visitor.sms_consent_at&.iso8601,
      sms_reminders_withdrawn_at: @visitor.sms_consent_withdrawn_at&.iso8601,
      visits: visits.map do |visit|
        participation = participations[visit.id]
        { date: visit.scheduled_at.in_time_zone(visit.site.zone).iso8601, site: visit.site.name, host: visit.host_user&.name,
          type: visit.visitor_type.name, status: visit.status, purpose: visit.purpose,
          # Accord SMS de cette visite (NOT-07) et numéro donné par le lien (sms_phone) : droit d'accès complet (secu c120d86).
          sms: { opted_in: participation&.sms_opt_in == true, wifi_consent: participation&.sms_wifi_consent == true, phone: participation&.sms_phone } }
      end,
      check_ins: @visitor.check_ins.includes(:site).order(:arrived_at).map do |check_in|
        { site: check_in.site.name, arrived_at: check_in.arrived_at.iso8601, left_at: check_in.left_at&.iso8601,
          origin: check_in.origin, answers: check_in.answers, badge_number: check_in.badge_number, # V2-13 : numéro de badge saisi
          # Point 2 de la fiche V2 : ce que la personne a déclaré à la borne pour ce passage.
          declared: { salutation: check_in.declared_salutation, company: check_in.declared_company, job_title: check_in.declared_job_title }.compact,
          photo: check_in.photo.attached?, photo_consent_at: check_in.photo_consent_at&.iso8601 } # KIO-11 : jamais l'image
      end,
      signatures: Signature.where(visitor: @visitor).includes(:policy).order(:created_at).map do |signature|
        { policy: signature.policy.kind, version: signature.policy.version, signed_at: signature.created_at.iso8601, via: signature.via }
      end,
      # Questionnaires de pré-visite (VIS-13) : réponses et documents déposés (libellé, date et nom du fichier dans
      # l'archive de l'export complet, SubjectExportZip, qui porte le contenu).
      questionnaires: VisitVisitor.where(visitor_id: @visitor.id).where.not(questionnaire_at: nil).includes(:documents, visit: :site).map do |vv|
        { site: vv.visit.site.name, submitted_at: vv.questionnaire_at.iso8601, answers: vv.questionnaire_answers,
          documents: vv.documents.map { |d| { request: d.request_key, uploaded_at: d.uploaded_at.iso8601, file: document_path(d) } } }
      end,
      # Point 2 de la fiche V2 : corrections proposées à la borne sur sa fiche, en attente de l'accueil (valeurs proposées).
      # Jeton retiré à la borne (passage sur une autre fiche) : la saisie est celle d'une autre identité, jamais dans
      # l'export de cette fiche (m1) ; purgée normalement.
      corrections: VisitorCorrection.joins(:check_in).where(visitor_id: @visitor.id, check_ins: { visitor_id: @visitor.id })
                                    .order(:created_at).map do |correction|
        { proposed_at: correction.created_at.iso8601, changes: correction.proposed_changes.transform_values(&:last) }
      end,
      tasks: Task.where(visitor_id: @visitor.id).where.not(confirmed_at: nil).map do |task|
        { label: TaskList.label(task.label_i18n, I18n.locale), confirmed_at: task.confirmed_at.iso8601, via: task.confirmed_via }
      end
    }
  end

  # Documents déposés par cette personne dans l'entité courante (VIS-13), déchiffrés : { path:, bytes: } pour l'archive.
  def documents
    VisitorDocument.joins(:visit_visitor).where(visit_visitors: { visitor_id: @visitor.id }).includes(:visit_visitor, file_attachment: :blob)
                   .order(:id).select { |document| document.file.attached? }.map { |document| { path: document_path(document), bytes: document.file.download } }
  end

  # Nom dans l'archive : jamais le nom de fichier d'origine (donnée libre), seulement la date, la demande et l'identifiant public (jamais l'id séquentiel, règle 3).
  def document_path(document)
    "documents/#{document.uploaded_at.to_date.iso8601}-#{document.request_key}-#{document.public_id}#{File.extname(document.file.filename.to_s)}"
  end

  def erase!
    raise DuringEvacuation if listed_in_evacuation?

    purge = RetentionPurge.new
    counts = Hash.new(0)
    ActiveRecord::Base.transaction do
      # Heures des intervenants (STA-05) : pour un indépendant, l'entreprise est son nom ; elle sort des agrégats.
      # Entreprise de la fiche ET entreprises déclarées à la borne sur ses passages (point 2 de la fiche V2).
      companies = [ @visitor.company, *CheckIn.where(visitor_id: @visitor.id).filter_map(&:declared_company) ]
      forgotten = companies.uniq { |c| c.to_s.squish.downcase }.sum { |company| ContractorHours.forget_company!(company) }
      counts["contractor_stats_anonymized"] += forgotten if forgotten.positive?
      visit_ids = VisitVisitor.where(visitor_id: @visitor.id).pluck(:visit_id)
      shared = VisitVisitor.where(visit_id: visit_ids).where.not(visitor_id: @visitor.id).distinct.pluck(:visit_id)
      sole = visit_ids - shared
      # Visites partagées avec d'autres visiteurs : seuls ses envois, passages et sa participation partent.
      # SMS de NOT-07 : destinataire au format E.164, retrouvé par le téléphone du visiteur (revue sécurité, MEDIUM-2).
      # Numéros d'accord SMS donnés par le lien de ses visites (visit_visitors.sms_phone) compris.
      code = Seuil.config.dig(:sms_gateway, :default_country_code)
      numbers = [ @visitor.phone, *VisitVisitor.where(visitor_id: @visitor.id).map(&:sms_phone) ].compact_blank
      recipients = [ @visitor.email, *numbers.map { |n| Seuil::Adapters::Sms::PhoneNumber.e164(n, default_country_code: code) } ].compact_blank.uniq
      Notification.where(visit_id: shared).find_each { |n| n.delete if recipients.include?(n.recipient) }
      # E-mail de démonstration gardé tel que reçu (DemoMail) : l'avis à l'hôte d'une visite partagée peut nommer la
      # personne ; son contenu part aussi (la ligne reste, sans contenu).
      Notification.where(visit_id: shared, channel: "email").where.not(demo_body: nil).update_all(demo_body: nil) # rubocop:disable Rails/SkipsModelValidations
      @visitor.check_ins.where(visit_id: shared).find_each do |check_in|
        [ Badge, WifiCredential, RollCallMark, WatchlistAlert, VisitorCorrection ].each { |model| model.where(check_in_id: check_in.id).delete_all }
        check_in.photo.purge if check_in.photo.attached? # pas de visage orphelin (G5 PC2 lot 3)
        # Passage signé (ajout seul) : gardé sans photo ni réponses, comme RetentionPurge#purge_visits (KIO-11 × RGPD-04).
        next counts["check_ins_anonymized"] += 1 if Signature.exists?(check_in_id: check_in.id) && check_in.update_columns(data: nil, badge_number: nil, declared_salutation: nil, declared_company: nil, declared_job_title: nil) # rubocop:disable Rails/SkipsModelValidations
        check_in.delete
        counts["check_ins_deleted"] += 1
      end
      VisitorDocument.joins(:visit_visitor).where(visit_visitors: { visitor_id: @visitor.id }).find_each(&:destroy!) # VIS-13
      VisitVisitor.where(visitor_id: @visitor.id, visit_id: shared).delete_all
      Task.where(visitor_id: @visitor.id, visit_id: shared).delete_all
      purge.remove_visits!(Visit.where(id: sole).to_a)
      # Plus aucun passage non signé : le visiteur est supprimé, ou anonymisé s'il est lié à une signature.
      purge.remove_visitor!(@visitor.reload)
    end
    purge.counts.merge(counts) { |_k, a, b| a + b }
  end

  private

  def listed_in_evacuation?
    @visitor.check_ins.includes(:site).any? do |check_in|
      evacuation = CrossTenant::Emergency.ongoing(check_in.site)
      evacuation && CrossTenant::Emergency.listed_subject(evacuation, check_in.public_id)
    end
  end
end
