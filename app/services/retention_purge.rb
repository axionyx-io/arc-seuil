# frozen_string_literal: true

# Purge de conservation (ADM-12, RGPD-01, RGPD-02), sous la portée de l'entité, selon ses règles (retention_rules) :
# - visites dont la date est plus ancienne que la règle « visits » : tâches, liens, envois, alertes de la liste de
#   surveillance, badges, accès Wi-Fi, marques d'appel et participations SUPPRIMÉS ; passages et visite supprimés, sauf
#   s'ils sont liés à une signature : la table des signatures est en ajout seul (KIO-05) ; ces passages et visites sont
#   alors ANONYMISÉS (réponses, motif, titre effacés) et l'IMAGE des signatures du passage est effacée ;
# - visiteurs sans plus aucune visite ni passage, inchangés depuis la même durée : supprimés, ou anonymisés s'ils sont
#   liés à une signature, avec l'IMAGE de toutes leurs signatures ;
# - photos (règle « photos ») : pièces jointes effacées ;
# - image d'une signature (ADR-0025 B1, décision d'Axionyx du 02/11/2026) : effacée avec les données du visiteur, ci-dessus ;
#   la ligne reste comme preuve (date, version, empreinte du texte signé), son empreinte d'image passe à NULL ;
# - lignes de signature et journal d'audit : JAMAIS purgés ici (ajout seul ; ADR-0025, partie B non décidée) ;
# - liste de surveillance : la règle « watchlist » fixe la revue annuelle (SEC-01), pas une purge ;
# - colis remis ou rendus (OPT-01, règle « parcels ») : supprimés avec la photo de l'étiquette et l'image de la signature
#   de remise, une fois la durée passée depuis leur clôture ; un colis jamais retiré est tenu pour abandonné et purgé
#   de même, la durée comptée depuis sa réception (revue sécurité 965f1d9, LOW : sinon gardé à vie avec sa photo) ;
# - présences des employés (OPT-02, règle « employee_presence », donnée RH) : supprimées à la fin de la journée du
#   site plus N jours, avec les marques d'appel qui les désignent (CrossTenant::Emergency) ; une présence OUVERTE de
#   moins de 48 heures n'est jamais supprimée (employé encore sur site, G5 du 13/11 21h54) ;
# - heures des intervenants (STA-05) : l'entreprise gardée dans l'agrégat (réglage de l'entité) est effacée pour les
#   jours dont les passages sont purgés ; les heures restent, sans entreprise ;
# - livraisons de webhooks (INT-08, donnée technique sans donnée personnelle) : supprimées WebhookDelivery::KEEP_DAYS
#   jours après leur dernière mise à jour, livrées, abandonnées ou restées « queued » sans job (file vidée, restauration :
#   aucune reprise ne dure 30 jours, 8 essais au plus) ; comptées dans l'aperçu ;
# - propositions Outlook (INT-11) : 30 jours après leur réception, ou avec leur visite ; un visiteur effacé en est retiré ;
# - sessions d'enregistrement sur téléphone (KIO-14) des kiosques des sites de l'entité : supprimées un jour après leur
#   échéance (empreinte de jeton seule, aucune donnée personnelle ; G5 Axionyx du 14/11 13h42, LOW).
# `preview` compte sans rien écrire ; `run!` purge et journalise des comptes (purge.executed), jamais un nom.
class RetentionPurge
  ANONYMOUS = "—"
  # Propositions Outlook (INT-11, VIS-15 : objet, participants) : gardées 30 jours après leur réception, le temps que
  # l'hôte décide ; la visite confirmée porte ensuite seule les données.
  INVITATIONS_KEPT = 30.days
  # Sessions sur téléphone (KIO-14) : gardées un jour après leur échéance (refus « expiré » lisibles), puis supprimées.
  REMOTE_SESSIONS_KEPT = 1.day
  BATCH = 500

  attr_reader :counts

  def initialize(now: Time.current)
    @now = now
    @counts = Hash.new(0)
  end

  def preview
    cutoff = cutoff_for("visits")
    old = old_visits(cutoff)
    signed = signed_visit_ids(old)
    { "visits_deleted" => old.where.not(id: signed).count, "visits_anonymized" => signed.size,
      "visitors" => stale_visitors(cutoff).count, "photos" => old_photos.count,
      "signature_images" => signature_images_due(old, cutoff).count, "signatures" => "kept", "audit" => "kept",
      "parcels" => old_parcels.count, "employee_presences" => old_employee_presences.count,
      "webhook_deliveries" => WebhookDelivery.expired(@now).count,
      "invitations" => old_invitations.count, "kiosk_remote_sessions" => old_remote_sessions.count }
  end

  def run!
    cutoff = cutoff_for("visits")
    old_visits(cutoff).in_batches(of: BATCH) { |batch| remove_visits!(batch.to_a) }
    stale_visitors(cutoff).find_each { |visitor| purge_visitor(visitor) }
    old_photos.find_each { |attachment| attachment.purge && @counts["photos"] += 1 }
    old_parcels.find_each { |parcel| parcel.destroy! && @counts["parcels"] += 1 }
    old_employee_presences.in_batches(of: BATCH) do |batch|
      ids = batch.pluck(:id)
      CrossTenant::Emergency.forget_employee_presences!(ids)
      @counts["employee_presences"] += EmployeePresence.where(id: ids).delete_all
    end
    # STA-05 : l'entreprise gardée dans les heures des intervenants (réglage de l'entité) suit la durée des passages.
    cleared = ContractorHours.expire_companies!(cutoff.to_date)
    # INT-08 : sinon la table grandit sans borne (une ligne et sa charge utile par événement et par point).
    WebhookDelivery.expired(@now).in_batches(of: BATCH) { |batch| @counts["webhook_deliveries"] += batch.delete_all }
    @counts["contractor_companies_cleared"] += cleared if cleared.positive?
    @counts["invitations"] += old_invitations.delete_all
    @counts["kiosk_remote_sessions"] += old_remote_sessions.delete_all
    # Types de visiteurs retirés que plus rien ne cite (V2-14) ; après les visites purgées ci-dessus.
    retired = VisitorType.purge_retired!
    @counts["visitor_types"] += retired if retired.positive?
    RetentionRule.where(data_type: %w[visits photos parcels employee_presence]).update_all(last_purge_at: @now) # rubocop:disable Rails/SkipsModelValidations
    Seuil::Audit.record("purge.executed", actor: "retention", subject: ActsAsTenant.current_tenant,
                                          after: @counts.merge("cutoff" => cutoff.to_date.iso8601))
    self
  end

  # Supprime des visites et tout ce qui en dépend ; anonymise ce qui est lié à une signature (voir l'en-tête). Sert
  # aussi à l'effacement d'une personne (RGPD-04, DataSubject).
  def remove_visits!(visits)
    purge_visits(visits)
  end

  # Supprime le visiteur, ou l'anonymise s'il est lié à une signature (ajout seul).
  def remove_visitor!(visitor)
    purge_visitor(visitor)
  end

  private

  def cutoff_for(type)
    @now - (RetentionRule.find_by(data_type: type)&.days || RetentionRule::DEFAULTS.fetch(type)).days
  end

  # Colis clos (remis ou rendus) depuis plus longtemps que la règle « parcels ».
  def old_parcels
    cutoff = cutoff_for("parcels")
    Parcel.closed.where(closed_at: ...cutoff).or(Parcel.awaiting.where(received_at: ...cutoff))
  end

  # Présences d'employés dont la journée (heure de leur site) est finie depuis plus de N jours (règle
  # « employee_presence ») : arrivées avant le début du jour « aujourd'hui − N » du site.
  def old_employee_presences
    days = RetentionRule.find_by(data_type: "employee_presence")&.days || RetentionRule::DEFAULTS.fetch("employee_presence")
    scopes = ActsAsTenant.current_tenant.sites.where.not(id: evacuating_site_ids).map do |site|
      cutoff = (@now.in_time_zone(site.zone).to_date - days).in_time_zone(site.zone).beginning_of_day
      EmployeePresence.where(site_id: site.id, arrived_at: ...cutoff)
    end
    old = scopes.reduce { |all, scope| all.or(scope) } || EmployeePresence.none
    old.where.not(left_at: nil).or(old.where(arrived_at: ...(@now - EmployeePresence::PURGE_OPEN_GRACE)))
  end

  # Propositions Outlook (INT-11) reçues depuis plus de INVITATIONS_KEPT.
  def old_invitations
    InboundInvitation.where(received_at: ...(@now - INVITATIONS_KEPT))
  end

  # Sessions sur téléphone (KIO-14) des kiosques des sites de l'entité, échues depuis plus de REMOTE_SESSIONS_KEPT.
  def old_remote_sessions
    kiosks = Kiosk.where(site_id: SiteTenant.where(tenant_id: ActsAsTenant.current_tenant.id).select(:site_id)).select(:id)
    KioskRemoteSession.where(kiosk_id: kiosks).where(expires_at: ...(@now - REMOTE_SESSIONS_KEPT))
  end

  # Visites dont la date est plus ancienne que la durée de conservation, quel que soit leur statut ; jamais sur un site
  # en évacuation (URG-01, audit du 16/11 : un passage purgé disparaîtrait de la liste d'urgence), reprises la nuit suivante.
  def old_visits(cutoff)
    Visit.where(scheduled_at: ...cutoff).where.not(site_id: evacuating_site_ids)
  end

  # Sites de l'entité où une évacuation est ouverte (lancée par n'importe quelle entité du site).
  def evacuating_site_ids
    @evacuating_site_ids ||= ActsAsTenant.current_tenant.sites.select { |site| CrossTenant::Emergency.ongoing(site) }.map(&:id)
  end

  # Images des signatures que la purge effacerait : celles des passages signés de visites échues et celles des visiteurs
  # sans visite récente (même approximation que le compte des visiteurs de l'aperçu).
  def signature_images_due(old, cutoff)
    with_image = Signature.where.not(image_sha256: nil)
    with_image.where(check_in_id: CheckIn.where(visit_id: old.select(:id)).select(:id))
              .or(with_image.where(visitor_id: stale_visitors(cutoff).select(:id)))
  end

  def signed_visit_ids(scope)
    CheckIn.where(visit_id: scope.select(:id), id: Signature.select(:check_in_id)).distinct.pluck(:visit_id)
  end

  def purge_visits(visits)
    ids = visits.map(&:id)
    check_ins = CheckIn.where(visit_id: ids)
    signed_check_ins = check_ins.where(id: Signature.select(:check_in_id)).pluck(:id)
    deletable_check_ins = check_ins.where.not(id: signed_check_ins).pluck(:id)
    all_check_ins = signed_check_ins + deletable_check_ins

    Task.where(visit_id: ids).delete_all
    VisitLink.where(visit_id: ids).delete_all
    # Questionnaire de pré-visite (VIS-13) : documents effacés (fichiers compris), réponses vidées ; numéro de l'accord SMS
    # de la visite (NOT-07) vidé aussi (revue c120d86, MEDIUM RGPD).
    VisitorDocument.joins(:visit_visitor).where(visit_visitors: { visit_id: ids }).find_each(&:destroy!)
    # Langue choisie par le visiteur pour cette visite (ADM-13) : préférence personnelle, vidée aussi (G5 finale du 28/11).
    VisitVisitor.where(visit_id: ids).update_all(questionnaire_data: nil, sms_phone: nil, locale: nil) # rubocop:disable Rails/SkipsModelValidations
    Notification.where(visit_id: ids).delete_all
    InboundInvitation.where(visit_id: ids).delete_all # propositions Outlook de ces visites (INT-11)
    WatchlistAlert.where(visit_id: ids).or(WatchlistAlert.where(check_in_id: all_check_ins)).delete_all
    VisitorCorrection.where(check_in_id: all_check_ins).delete_all # point 2 de la fiche V2 : expire avec son passage
    Badge.where(check_in_id: all_check_ins).delete_all
    WifiCredential.where(check_in_id: all_check_ins).delete_all
    RollCallMark.where(check_in_id: all_check_ins).delete_all
    CheckIn.where(id: all_check_ins).find_each { |check_in| check_in.photo.purge if check_in.photo.attached? }
    # V2-13 : numéro de badge effacé avec les réponses (le passage signé, gardé comme preuve, n'en porte plus).
    CheckIn.where(id: signed_check_ins).find_each { |check_in| check_in.update_columns(data: nil, badge_number: nil, declared_salutation: nil, declared_company: nil, declared_job_title: nil) } # rubocop:disable Rails/SkipsModelValidations
    erase_signature_images!(Signature.where(check_in_id: signed_check_ins))
    CheckIn.where(id: deletable_check_ins).delete_all

    signed_visits = CheckIn.where(id: signed_check_ins).distinct.pluck(:visit_id)
    deletable_visits = ids - signed_visits
    VisitVisitor.where(visit_id: deletable_visits).delete_all
    Visit.where(recurrence_parent_id: deletable_visits).update_all(recurrence_parent_id: nil) # rubocop:disable Rails/SkipsModelValidations
    Visit.where(id: deletable_visits).delete_all
    Visit.where(id: signed_visits).find_each do |visit|
      visit.update_columns(purpose: nil, announcement_title: nil, announcement_audience: nil, anonymized_at: @now) # rubocop:disable Rails/SkipsModelValidations
    end
    anonymize_signed_visitors!(signed_visits)
    @counts["visits_deleted"] += deletable_visits.size
    @counts["visits_anonymized"] += signed_visits.size
    @counts["check_ins_deleted"] += deletable_check_ins.size
    @counts["check_ins_anonymized"] += signed_check_ins.size
  end

  # ADR-0025 A.2 : le visiteur d'une visite signée gardée est anonymisé dès qu'il n'a plus aucune visite gardée en clair
  # (audit neutre du 26/11, RGPD-02 : il restait nominatif au registre, sa participation l'excluant de stale_visitors).
  # Une personne revenue depuis garde son nom pour ses visites récentes ; l'ancienne visite, elle, n'en montre plus
  # (visits.anonymized_at).
  def anonymize_signed_visitors!(visit_ids)
    return if visit_ids.empty?

    visitor_ids = VisitVisitor.where(visit_id: visit_ids).distinct.pluck(:visitor_id) | CheckIn.where(visit_id: visit_ids).distinct.pluck(:visitor_id)
    live = Visit.where(anonymized_at: nil).select(:id)
    kept = VisitVisitor.where(visitor_id: visitor_ids, visit_id: live).distinct.pluck(:visitor_id) |
           CheckIn.where(visitor_id: visitor_ids, visit_id: live).distinct.pluck(:visitor_id)
    Visitor.where(id: visitor_ids - kept).find_each { |visitor| anonymize_visitor!(visitor) unless visitor.anonymized? }
  end

  # Visiteurs sans visite ni passage restants, inchangés depuis la durée de conservation.
  def stale_visitors(cutoff)
    # Un visiteur déjà anonymisé est « modifié » à ce moment-là : il ne revient pas avant une nouvelle période.
    Visitor.where(updated_at: ...cutoff).where.not(id: VisitVisitor.select(:visitor_id)).where.not(id: CheckIn.select(:visitor_id))
  end

  def purge_visitor(visitor)
    visitor.photo.purge if visitor.photo.attached?
    # Propositions de la borne (point 2 de la fiche V2) sur sa fiche ou sur ses passages : jamais au-delà de la personne.
    VisitorCorrection.where(visitor_id: visitor.id).or(VisitorCorrection.where(check_in_id: CheckIn.where(visitor_id: visitor.id).select(:id))).delete_all
    # Liens nominatifs encore attachés (visite partagée, visiteur retiré d'une visite) : sinon la clé étrangère empêche
    # la suppression (G5 PC2 lot 3).
    VisitLink.where(visitor_id: visitor.id).delete_all
    remove_from_invitations!(visitor)
    # Participations gardées (visites signées) : plus aucun numéro d'accord SMS (NOT-07, revue c120d86).
    VisitVisitor.where(visitor_id: visitor.id).update_all(sms_phone: nil) # rubocop:disable Rails/SkipsModelValidations
    if Signature.exists?(visitor_id: visitor.id) || VisitVisitor.exists?(visitor_id: visitor.id) || CheckIn.exists?(visitor_id: visitor.id)
      anonymize_visitor!(visitor)
    else
      visitor.delete
      @counts["visitors_deleted"] += 1
    end
  end

  # Gardé (lié à une signature ou à une visite signée), sans plus aucune donnée personnelle.
  def anonymize_visitor!(visitor)
    visitor.photo.purge if visitor.photo.attached?
    remove_from_invitations!(visitor)
    VisitLink.where(visitor_id: visitor.id).delete_all
    # Langue mémorisée (ADM-13, visitors.locale et visit_visitors.locale) : préférence personnelle, effacée avec le reste
    # (G5 finale du 28/11 22h49) ; l'effacement à la demande (DataSubject) passe par ici.
    VisitVisitor.where(visitor_id: visitor.id).update_all(sms_phone: nil, locale: nil) # rubocop:disable Rails/SkipsModelValidations
    # anonymized_at (observation du contrôle qualité du 28/11) : la fiche sort du carnet et de la recherche de contacts
    # (VIS-10) ; posée dans la même écriture, gardée à sa première valeur (une fiche déjà anonymisée n'est pas « modifiée »).
    visitor.update!(first_name: nil, last_name: ANONYMOUS, company: nil, job_title: nil, email: nil, phone: nil, custom_fields: nil, owner_user_id: nil,
                    locale: nil, salutation: nil, sms_consent_at: nil, sms_consent_withdrawn_at: nil,
                    anonymized_at: visitor.anonymized_at || @now) # email_digest effacé avec le courriel
    erase_signature_images!(Signature.where(visitor_id: visitor.id))
    @counts["visitors_anonymized"] += 1
  end

  # Propositions Outlook (INT-11) qui citent ce visiteur (participants chiffrés, comparés après lecture ; 30 jours au
  # plus) : il en est retiré ; une proposition sans plus aucun participant reste, sans lui.
  def remove_from_invitations!(visitor)
    email = visitor.email.to_s.downcase
    return if email.empty?

    InboundInvitation.where(received_at: (@now - INVITATIONS_KEPT)..).find_each do |invitation|
      kept = Array(invitation.attendees).reject { |a| a["email"] == email }
      invitation.update!(attendees: kept) if kept.size != Array(invitation.attendees).size
    end
  end

  # ADR-0025 B1 : image de la signature effacée, preuve gardée. Dans la transaction en cours (purge ou effacement
  # RGPD-04) : pièce jointe supprimée SANS toucher la ligne de signature (ajout seul : `delete`, pas de `touch`) et
  # empreinte de l'image mise à NULL (seule écriture que le trigger permet). Après la validation : blob purgé, ligne
  # et fichier chiffré du stockage ; une annulation laisse donc l'image intacte.
  def erase_signature_images!(signatures)
    ids = signatures.pluck(:id)
    return if ids.empty?

    attachments = ActiveStorage::Attachment.where(record_type: "Signature", name: "image", record_id: ids)
    blobs = ActiveStorage::Blob.where(id: attachments.select(:blob_id)).to_a
    attachments.delete_all
    erased = Signature.where(id: ids).where.not(image_sha256: nil).update_all(image_sha256: nil) # rubocop:disable Rails/SkipsModelValidations
    @counts["signature_images_erased"] += erased
    ActiveRecord.after_all_transactions_commit { blobs.each(&:purge) }
  end

  def old_photos
    cutoff = cutoff_for("photos")
    ActiveStorage::Attachment.where(name: "photo", record_type: %w[Visitor CheckIn], created_at: ...cutoff)
                             .where("(record_type = 'Visitor' AND record_id IN (?)) OR (record_type = 'CheckIn' AND record_id IN (?))",
                                    Visitor.select(:id), CheckIn.select(:id))
  end
end
