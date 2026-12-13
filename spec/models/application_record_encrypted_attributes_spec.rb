# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-02 (purge), RGPD-04 (effacement et export d'une personne). Garde de l'inventaire des
# colonnes personnelles (G5 Axionyx du 14/11, après la revue c120d86 : visit_visitors.sms_phone survivait à la purge
# et à l'effacement ; puis 11h22 : prouver par COMPORTEMENT, colonnes non chiffrées comprises).
# 1. Complétude : toute colonne chiffrée (encrypts) d'un modèle, et TOUTE colonne des tables qui portent l'identité
#    d'un visiteur, est classée ici ; une colonne ajoutée sans classement fait échouer la spec.
# 2. Comportement : un marqueur unique est posé dans chaque colonne personnelle d'un visiteur ; il figure dans l'export
#    réel (DataSubject#export), puis n'existe plus nulle part dans ces tables après l'effacement réel (DataSubject#erase!)
#    ni après la purge réelle (RetentionPurge#run!), pour une visite SIGNÉE (lignes gardées, anonymisées).
# Comportement : le marqueur doit être exporté, puis effacé et purgé.
# Chaîne : raison pour laquelle la colonne n'est pas une donnée identifiante d'un visiteur à exporter.
RSpec.describe ApplicationRecord, ".encrypted_attributes", :roles do
  PERSONAL = :personal # rubocop:disable RSpec/LeakyConstantDeclaration
  TECH = "technique : identifiant, clé, statut, horodatage ou compteur, supprimé ou gardé avec la ligne" # rubocop:disable RSpec/LeakyConstantDeclaration
  VISITOR_TABLES = %w[Visitor VisitVisitor CheckIn Visit Notification VisitorCorrection].freeze # rubocop:disable RSpec/LeakyConstantDeclaration
  INVENTORY = { # rubocop:disable RSpec/LeakyConstantDeclaration
    # Visiteur (carnet)
    "Visitor#first_name" => PERSONAL, "Visitor#last_name" => PERSONAL, "Visitor#company" => PERSONAL,
    "Visitor#email" => PERSONAL, "Visitor#phone" => PERSONAL, "Visitor#custom_fields" => PERSONAL,
    "Visitor#name_normalized" => "empreinte de recherche dérivée du nom, réécrite avec le nom (anonymisation)",
    "Visitor#last_name_normalized" => "empreinte de recherche dérivée du nom, réécrite avec le nom",
    "Visitor#company_normalized" => "empreinte de recherche dérivée de l'entreprise, réécrite avec elle",
    "Visitor#owner_user_id" => "carnet de l'hôte (collaborateur), vidé à l'anonymisation",
    "Visitor#anonymized_at" => "date de l'anonymisation de la fiche, sans identité",
    "Visitor#email_digest" => "empreinte HMAC du courriel (V2-2, V2-3), dérivée de lui, effacée avec lui (anonymisation)",
    "Visitor#salutation" => "civilité (V2-4, ms/mr), effacée à l'anonymisation",
    # Point 2 de la fiche V2 : fonction du contact, valeurs déclarées au passage, propositions « Corrections du visiteur ».
    "Visitor#job_title" => PERSONAL,
    "Visitor#possible_duplicate_of_id" => "lien vers une autre fiche (doublon possible), sans identité ; vidé si elle disparaît",
    "CheckIn#declared_company" => PERSONAL, "CheckIn#declared_job_title" => PERSONAL,
    "CheckIn#declared_salutation" => "civilité déclarée au passage (ms/mr), effacée avec les autres valeurs déclarées",
    "VisitorCorrection#proposed_changes" => PERSONAL,
    "VisitorCorrection#check_in_id" => "passage de la proposition (lien), supprimée avec lui",
    "VisitorCorrection#kiosk_contact_created" => TECH,
    "VisitVisitor#sms_phone_source" => "source du numéro de la visite (borne ou lien), sans numéro",
    "VisitVisitor#sms_wifi_consent" => "case « accès Wi-Fi par SMS » de CETTE visite (décision 21h33), sans numéro",
    "Visitor#sms_consent_withdrawn_at" => "date du retrait de l'accord SMS (libellé du carnet), sans numéro ; effacée à l'anonymisation",
    "Visitor#sms_consent_at" => "date de l'accord SMS donné à la tablette (V2), sans numéro ; effacée à l'anonymisation",
    # Lot C (28/11, relu à la fusion) : jetons dérivés, jamais une donnée lisible de la personne.
    "VisitorSearchToken#token" => "empreinte de recherche (3 premières lettres d'un mot du nom), chiffrée déterministe comme " \
                                  "name_normalized, supprimée avec la fiche et reconstruite à l'anonymisation",
    "VisitLink#url_token" => "jeton du lien visiteur gardé chiffré tant qu'il est valable, effacé à l'échéance, à la fin " \
                             "de la visite et à l'effacement de la personne",
    # Participation
    "VisitVisitor#questionnaire_data" => PERSONAL, "VisitVisitor#sms_phone" => PERSONAL,
    "VisitVisitor#sms_opt_in" => "choix oui/non, sans identité ; exporté avec le numéro", "VisitVisitor#questionnaire_at" => TECH,
    "VisitVisitor#reminded_at" => TECH, "VisitVisitor#status" => TECH,
    # ADM-13 : code de langue des envois (fr, de, en), sans identité ; mémorisé sur le contact pour la visite suivante.
    "VisitVisitor#locale" => "code de langue des envois, sans identité", "Visitor#locale" => "code de langue des envois, sans identité",
    # Soir du 28/11, non sensibles : Visitor#anonymized_at (ci-dessus), CheckIn#open_visitor_id
    # (STRUCTURAL, ci-dessous) ; visit_links.revoked_reason (« replaced » ou vide) est hors de cet inventaire, qui ne lit que
    # les colonnes chiffrées et les tables d'un visiteur.
    # Passage
    "CheckIn#data" => PERSONAL,
    "CheckIn#photo_consent_sha256" => "empreinte du texte de consentement (pas de la photo)", "CheckIn#skipped_screens" => TECH,
    "CheckIn#origin" => TECH, "CheckIn#departure_origin" => TECH, "CheckIn#arrived_at" => TECH, "CheckIn#left_at" => TECH, "CheckIn#left_recorded_at" => TECH,
    "CheckIn#journey_version_id" => TECH, # V2-14 : version figée du parcours suivi (référence, rien de personnel)
    "CheckIn#safety_viewed_at" => TECH, "CheckIn#photo_consent_at" => TECH, "CheckIn#overstay_alerted_at" => TECH, "CheckIn#entrance_key" => TECH,
    # V2-13 : numéro du badge physique remis par l'accueil (« 1234 »), sans identité ; cherché en clair pour les doublons.
    "CheckIn#badge_number" => "numéro du badge physique remis, sans identité",
    # Visite
    "Visit#purpose" => PERSONAL,
    "Visit#announcement_title" => "texte de l'hôte pour l'intranet (VIS-12), vidé par la purge avec le motif",
    "Visit#announcement_audience" => "public de l'annonce intranet, vidé par la purge", "Visit#recurrence" => TECH,
    "Visit#scheduled_at" => TECH, "Visit#duration_min" => TECH, "Visit#status" => TECH, "Visit#recurrence_at" => TECH,
    "Visit#participants_count" => TECH, "Visit#anonymized_at" => TECH, "Visit#cancelled_at" => TECH, "Visit#calendar_sequence" => TECH, "Visit#announce" => TECH,
    "Visit#intranet_names" => TECH, "Visit#intranet_published_at" => TECH,
    # VIS-16 : décision d'approbation (collaborateur approbateur, date) et langue de l'invitation différée.
    "Visit#approved_by_id" => "collaborateur qui a approuvé (VIS-16), pas un visiteur", "Visit#approval_decided_at" => TECH,
    "Visit#invitation_locale" => TECH,
    # Envois
    "Notification#recipient" => "adresse ou numéro du visiteur (déjà exporté par l'identité) ; ligne supprimée à la purge et à l'effacement",
    "Notification#channel" => TECH, "Notification#simulated" => TECH, "Notification#template" => TECH, "Notification#locale" => TECH, "Notification#status" => TECH,
    "Notification#attempts" => TECH, "Notification#provider_ref" => TECH, "Notification#error" => "message de la passerelle, sans numéro (règle des adaptateurs)",
    "Notification#sent_at" => TECH,
    "Notification#cc" => "adresses en copie d'un avis de colis (V2-11) : accueil et délégué, collaborateurs de l'entité ; chiffrées",
    # Démonstration seulement (ADR-0028, addendum du 27/11) : texte du SMS remis par e-mail et adresse de la personne,
    # chiffrés ; jamais remplis hors démonstration ; ligne supprimée à la purge et à l'effacement.
    "Notification#demo_body" => "texte du SMS de démonstration (aperçu « Envois ») ; ligne supprimée à la purge et à l'effacement",
    "Notification#demo_email" => "adresse e-mail du destinataire d'un SMS de démonstration ; ligne supprimée à la purge et à l'effacement",
    "Notification#demo_relay" => TECH,
    # Propositions Outlook (INT-11, VIS-15) : purgées 30 jours après réception (RetentionPurge#old_invitations), retirées de
    # l'effacement d'un visiteur (remove_from_invitations!) ; la visite confirmée porte ensuite seule les données.
    "InboundInvitation#subject" => "objet de réunion d'un collaborateur, purgé à 30 jours",
    "InboundInvitation#location" => "lieu de réunion, purgé à 30 jours",
    "InboundInvitation#attendees" => "participants proposés : purgés à 30 jours, retirés à l'effacement du visiteur (remove_from_invitations!)",
    # Autres colonnes chiffrées
    "AuditEvent#before" => "journal en ajout seul, sans donnée personnelle par règle (docs/developpement.md, règle 3)",
    "AuditEvent#after" => "journal en ajout seul, sans donnée personnelle par règle",
    "ContractorStat#company" => "agrégat STA-05, effacé par ContractorHours.expire_companies! et forget_company!",
    "Parcel#collector_name" => "colis (OPT-01), règle de conservation « parcels », pas un visiteur",
    "Parcel#reference" => "colis (OPT-01), règle « parcels »",
    "SiteTenant#wifi_passphrase" => "secret de l'entité", "SiteTenant#wifi_passphrase_pending" => "secret de l'entité",
    "SsoProvider#client_secret" => "secret de l'entité", "Tenant#sms_gateway_credentials" => "secret de l'entité (INT-12)",
    "User#otp_backup_codes" => "collaborateur (compte)", "User#otp_secret" => "collaborateur (compte)", "User#phone" => "collaborateur (annuaire)",
    "WatchlistEntry#company" => "liste de surveillance (SEC-01), revue annuelle", "WatchlistEntry#first_name" => "liste de surveillance (SEC-01)",
    "WatchlistEntry#last_name" => "liste de surveillance (SEC-01)", "WatchlistEntry#name_normalized" => "liste de surveillance (SEC-01)",
    "WatchlistEntry#reason" => "liste de surveillance (SEC-01)", "WebhookEndpoint#secret" => "secret de l'entité (INT-08)",
    "WifiCredential#password" => "identifiant Wi-Fi, supprimé 24 h après la fin de validité et avec le passage",
    "SiteStaff#name" => "employé déclaré du site (V2-1), retiré à l'écran « Employés déclarés » ; pas un visiteur",
    "EvacuationStaff#name" => "photo de l'employé déclaré pour une évacuation (V2-1, URG-06), rapport figé ; pas un visiteur"
  }.freeze
  # Clés, liens vers d'autres lignes et horodatages de ligne : jamais une donnée de la personne.
  # rubocop:disable RSpec/LeakyConstantDeclaration
  # open_visitor_id : colonne générée (visitor_id du passage ouvert, index du passage ouvert unique, URG-01).
  STRUCTURAL = %w[id tenant_id public_id visit_id visitor_id open_visitor_id site_id kiosk_id host_user_id visitor_type_id
                  recurrence_parent_id created_by_id created_at updated_at].freeze
  # rubocop:enable RSpec/LeakyConstantDeclaration

  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  def classified_columns
    Rails.application.eager_load!
    encrypted = ApplicationRecord.descendants.reject(&:abstract_class?).flat_map { |m| m.encrypted_attributes.to_a.map { |a| "#{m.name}##{a}" } }
    tables = VISITOR_TABLES.flat_map { |name| name.constantize.column_names.reject { |c| STRUCTURAL.include?(c) }.map { |c| "#{name}##{c}" } }
    (encrypted + tables).uniq
  end

  it "classe chaque colonne chiffrée et chaque colonne des tables d'un visiteur, sans ligne pour une colonne disparue" do
    expect(classified_columns).to match_array(INVENTORY.keys)
  end

  # Un marqueur par colonne personnelle, posé sur une visite SIGNÉE (passage, visite et participation gardés).
  def marked_visitor!(at:)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "MqPrenom", last_name: "MqNom", company: "MqSociete", email: "mq@marque.example",
                                 phone: "+41790001122", custom_fields: { "badge" => "MqBadge" }, job_title: "MqFonction")
      visit = create(:visit, site: site, scheduled_at: at, purpose: "MqMotif")
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true, sms_phone: "+41790003344",
                             questionnaire_data: { "plaque" => "MqReponse" }.to_json, questionnaire_at: at)
      check_in = create(:check_in, visit: visit, site: site, visitor: visitor, arrived_at: at, answers: { "vehicule" => "MqPassage" },
                                   declared_company: "MqSocDeclaree", declared_job_title: "MqFonctionDeclaree")
      create(:signature, visitor: visitor, check_in: check_in)
      create(:visitor_correction, visitor: visitor, check_in: check_in, proposed_changes: { "company" => [ "MqSociete", "MqCorrection" ] })
      visitor
    end
  end

  MARKERS = { # rubocop:disable RSpec/LeakyConstantDeclaration
    "Visitor#first_name" => "MqPrenom", "Visitor#last_name" => "MqNom", "Visitor#company" => "MqSociete",
    "Visitor#email" => "mq@marque.example", "Visitor#phone" => "+41790001122", "Visitor#custom_fields" => "MqBadge",
    "VisitVisitor#questionnaire_data" => "MqReponse", "VisitVisitor#sms_phone" => "+41790003344",
    "CheckIn#data" => "MqPassage", "Visit#purpose" => "MqMotif", "Visitor#job_title" => "MqFonction",
    "CheckIn#declared_company" => "MqSocDeclaree", "CheckIn#declared_job_title" => "MqFonctionDeclaree",
    "VisitorCorrection#proposed_changes" => "MqCorrection"
  }.freeze

  # Toutes les valeurs lisibles (déchiffrées) des tables d'un visiteur, en une chaîne.
  def stored_text
    with_tenant(acme) do
      VISITOR_TABLES.flat_map { |name| name.constantize.all.map { |row| row.attributes.values.map(&:to_s) } }.join(" ")
    end
  end

  it "a un marqueur pour chaque colonne personnelle" do
    expect(MARKERS.keys).to match_array(INVENTORY.select { |_, fate| fate == PERSONAL }.keys)
  end

  it "restitue chaque colonne personnelle dans l'export, puis n'en garde rien après l'effacement" do
    visitor = marked_visitor!(at: 2.days.ago)
    export = with_tenant(acme) { DataSubject.new(visitor).export.to_json }
    expect(MARKERS.reject { |_, marker| export.include?(marker) }.keys).to eq([])
    with_tenant(acme) { DataSubject.new(visitor.reload).erase! }
    text = stored_text
    expect(MARKERS.select { |_, marker| text.include?(marker) }.keys).to eq([])
  end

  # La fiche du visiteur suit sa propre règle (visiteur sans plus aucune visite ni passage, RetentionPurge#stale_visitors) ;
  # ici, les colonnes que la purge traite visite par visite.
  it "n'en garde rien dans la visite, la participation et le passage après la purge de conservation" do
    marked_visitor!(at: 3.years.ago)
    with_tenant(acme) { RetentionPurge.new.run! }
    text = stored_text
    expect(MARKERS.reject { |column, _| column.start_with?("Visitor#") }.select { |_, marker| text.include?(marker) }.keys).to eq([])
  end
end
