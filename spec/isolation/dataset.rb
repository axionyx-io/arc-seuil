# frozen_string_literal: true

# Jeu de données symétrique Acme SA / Globex SA pour les tests d'isolation (SECU-04, plan §6).
#
# Chaque modèle à tenant DOIT avoir un constructeur enregistré ici ; structure_spec échoue sinon.
# Chaque enregistrement Globex porte un canari textuel unique : s'il apparaît dans une lecture faite
# sous Acme, il y a fuite.
module IsolationDataset
  Entry = Struct.new(:acme, :globex, keyword_init: true)

  BUILDERS = {}

  module_function

  # Enregistre le constructeur d'un modèle : bloc(tenant, canari, contexte) → enregistrement créé.
  def register(model, &block)
    BUILDERS[model.name] = block
  end

  def builder_for(model)
    BUILDERS[model.name]
  end

  def scoped_models
    Rails.application.eager_load!
    ApplicationRecord.descendants.reject(&:abstract_class?).select { |m| m.respond_to?(:scoped_by_tenant?) && m.scoped_by_tenant? }.sort_by(&:name)
  end

  # Construit les deux jeux de données ; retourne un contexte { acme:, globex:, canary:, records: { Model => Entry } }.
  def build(factory)
    acme = factory.create(:tenant, :acme)
    globex = factory.create(:tenant, :globex)
    hall = factory.create(:site, name: "Hall commun", tenants: [ acme, globex ])
    acme_site = factory.create(:site, name: "Acme — siège", tenants: [ acme ])
    globex_site = factory.create(:site, name: "Globex — siège", tenants: [ globex ])
    canary = "GLOBEX-CANARY-#{SecureRandom.hex(8)}"
    Seuil::Permissions.install_built_in_roles!

    context = { acme: acme, globex: globex, hall: hall, sites: { acme => acme_site, globex => globex_site },
                canary: canary, records: {}, factory: factory }

    # Rôle : table non scopée (rôles intégrés à tenant_id NULL), mais un rôle personnalisé appartient à une entité.
    (scoped_models + [ Role ]).each do |model|
      builder = builder_for(model) or raise "IsolationDataset : aucun constructeur pour #{model.name}"
      a = ActsAsTenant.with_tenant(acme) { builder.call(acme, "ACME-#{SecureRandom.hex(4)}", context) }
      g = ActsAsTenant.with_tenant(globex) { builder.call(globex, canary, context) }
      context[:records][model] = Entry.new(acme: a, globex: g)
    end
    context
  end

  # --- Constructeurs des modèles du cœur (étape 3). Les modèles métier s'ajoutent à l'étape 5. ---

  register(RoleAssignment) do |tenant, marker, ctx|
    user = ctx[:factory].create(:user, name: "Hôte #{marker}", login: "user-#{marker.downcase}")
    ctx[:factory].create(:role_assignment, tenant: tenant, user: user, role: Role.built_in.find_by!(key: "host"),
                         source: "ad_group", ad_group_dn: "cn=#{marker},ou=groups,dc=example")
  end

  # Rôle personnalisé de l'entité (ADM-09) : la table roles n'est pas scopée (rôles intégrés à tenant_id NULL).
  register(Role) do |tenant, marker, ctx|
    ctx[:factory].create(:role, tenant: tenant, key: "custom_#{marker.downcase.gsub(/[^a-z0-9]/, "")}"[0, 60],
                                name_i18n: { "fr" => "Rôle #{marker}" })
  end

  register(ApiToken) do |tenant, marker, ctx|
    ctx[:factory].create(:api_token, tenant: tenant, name: "Jeton #{marker}")
  end
end

# --- Constructeurs des modèles métier (étape 5). Le marqueur est glissé dans un champ texte lisible
# --- (nom, motif, libellé…) pour que le canari Globex soit détectable dans toute sérialisation.
module IsolationDataset
  site_for = ->(tenant, ctx) { ctx[:sites].fetch(tenant) }

  register(VisitorType) { |_t, m, ctx| ctx[:factory].create(:visitor_type, key: "type_#{m.downcase.tr('-', '_')}", name_i18n: { "fr" => m }) }
  register(FormField) { |_t, m, ctx| ctx[:factory].create(:form_field, label_i18n: { "fr" => m }) }
  # Version figée du parcours (V2 point 14) : le canari est un libellé de réglage d'étape, lisible dans le document.
  register(JourneyVersion) do |_t, m, ctx|
    type = ctx[:factory].create(:visitor_type, key: "journey_#{m.downcase.gsub(/[^a-z0-9]/, '_')}"[0, 60], name_i18n: { "fr" => m })
    document = Journey::Legacy.document_for(type.flow, [])
    document["nodes"].find { |node| node["step"] == "host" }["settings"] = { "note" => m }
    ctx[:factory].create(:journey_version, :frozen, visitor_type: type, document: document)
  end
  register(Visitor) { |_t, m, ctx| ctx[:factory].create(:visitor, last_name: m, company: m) }
  # Jeton de recherche par début de mot (VIS-10) : celui que la fiche au canari a créé (3 lettres du canari).
  register(VisitorSearchToken) { |_t, m, ctx| ctx[:factory].create(:visitor, last_name: m, first_name: nil, company: nil).search_tokens.first }
  register(Visit) { |t, m, ctx| ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m) }
  register(VisitVisitor) do |t, m, ctx|
    ctx[:factory].create(:visit_visitor, visit: ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m),
                                         visitor: ctx[:factory].create(:visitor, last_name: m))
  end
  # Document de pré-visite (VIS-13) : la clé de demande porte le canari.
  # Image d'un contenu riche (ADR-0030 §4) : le nom de fichier porte le canari.
  register(RichTextAsset) do |_t, m, _ctx|
    png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
    asset = RichTextAsset.new(filename: "#{m}.png", content_type: "image/png", byte_size: png.bytesize, width: 1, height: 1,
                              sha256: Digest::SHA256.hexdigest(png))
    asset.image.attach(io: StringIO.new(png), filename: "image.png", content_type: "image/png")
    asset.save!
    asset
  end
  register(VisitorDocument) do |t, m, ctx|
    participation = ctx[:factory].create(:visit_visitor, visit: ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m),
                                                         visitor: ctx[:factory].create(:visitor, last_name: m))
    VisitorDocument.create!(visit_visitor: participation, request_key: "doc_#{m.downcase.gsub(/[^a-z0-9]/, '_')}"[0, 64], uploaded_at: Time.current)
  end
  # Préférences et assistant (NOT-05) : l'hôte délègue à un collègue de la même entité.
  register(NotificationPreference) do |t, m, ctx|
    host = ctx[:factory].create(:user, name: "Hôte #{m}", login: "pref-#{m.downcase}")
    delegate = ctx[:factory].create(:user, name: "Assistant #{m}", login: "assistant-#{m.downcase}")
    ctx[:factory].create(:role_assignment, tenant: t, user: delegate, role: Role.built_in.find_by!(key: "host"), source: "manual")
    NotificationPreference.create!(user: host, delegate_user: delegate, delegated_at: Time.current)
  end
  # Webhooks sortants (INT-08) : l'URL porte le canari ; une livraison par point.
  register(WebhookEndpoint) do |_t, m, _ctx|
    WebhookEndpoint.new(url: "https://hooks.example/#{m.downcase}", secret: "secret-#{m}", events: [ "visit.created" ]).tap { |e| e.send(:assign_public_id) && e.save!(validate: false) } # sans résolution DNS
  end
  register(WebhookDelivery) do |_t, m, _ctx|
    endpoint = WebhookEndpoint.new(url: "https://hooks.example/d-#{m.downcase}", secret: "s", events: [ "visit.created" ]).tap { |e| e.send(:assign_public_id) && e.save!(validate: false) } # sans résolution DNS
    endpoint.deliveries.create!(event: "visit.created", payload: { "marker" => m })
  end
  # Version publiée de la tablette (V2-18) : le canari est dans l'instantané (une part de démonstration).
  register(KioskRelease) do |t, m, ctx|
    ctx[:factory].create(:kiosk_release, site: site_for.call(t, ctx), snapshot: { "schema" => 1, "parts" => { "demo" => { "title" => m } } })
  end
  # Brouillon de mise en page de la tablette (V2-17) : le canari est dans le titre d'accueil.
  register(KioskLayout) do |t, m, ctx|
    ctx[:factory].create(:kiosk_layout, site: site_for.call(t, ctx), document: KioskLayoutDocument.build(welcome: { "fr" => m }))
  end
  # Colis reçus à l'accueil (OPT-01) : le transporteur et la référence portent le canari.
  register(Parcel) do |t, m, ctx|
    ctx[:factory].create(:parcel, site: site_for.call(t, ctx), recipient_user: ctx[:factory].create(:user, name: "Destinataire #{m}"),
                                  carrier: m, reference: m)
  end
  # Présence des employés (OPT-02) : le nom de l'employé porte le canari.
  register(EmployeeQrCode) { |_t, m, ctx| ctx[:factory].create(:employee_qr_code, user: ctx[:factory].create(:user, name: "Employé #{m}")) }
  register(EmployeePresence) do |t, m, ctx|
    ctx[:factory].create(:employee_presence, site: site_for.call(t, ctx), user: ctx[:factory].create(:user, name: "Employé #{m}"))
  end
  # Employés déclarés par site (V2-1) : le nom et le service portent le canari.
  register(SiteStaff) { |t, m, ctx| ctx[:factory].create(:site_staff, site: site_for.call(t, ctx), name: "Employé #{m}", department: m) }
  # Photo d'un employé déclaré pour une évacuation (V2-1, URG-06) : nom et service portent le canari.
  register(EvacuationStaff) do |t, m, ctx|
    staff = ctx[:factory].create(:site_staff, site: site_for.call(t, ctx), name: "Employé #{m}", department: m)
    evacuation = ctx[:factory].create(:evacuation, site: staff.site, started_at: 2.hours.ago, ended_at: 1.hour.ago) # terminée : jamais deux ouvertes
    EvacuationStaff.create!(evacuation: evacuation, site_staff: staff, name: staff.name, department: m)
  end
  register(CheckIn) do |t, m, ctx|
    visit = ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m)
    ctx[:factory].create(:check_in, visit: visit, visitor: ctx[:factory].create(:visitor, last_name: m), data: { "note" => m })
  end
  # Point 2 de la fiche V2 : proposition de la borne, sur la fiche montrée et le passage.
  register(VisitorCorrection) do |t, m, ctx|
    visit = ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m)
    visitor = ctx[:factory].create(:visitor, last_name: m)
    VisitorCorrection.create!(visitor: visitor, check_in: ctx[:factory].create(:check_in, visit: visit, visitor: visitor),
                              proposed_changes: { "company" => [ nil, m ] })
  end
  register(Badge) do |t, m, ctx|
    visit = ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m)
    ctx[:factory].create(:badge, check_in: ctx[:factory].create(:check_in, visit: visit), external_ref: m)
  end
  register(WifiCredential) do |t, m, ctx|
    visit = ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m)
    ctx[:factory].create(:wifi_credential, check_in: ctx[:factory].create(:check_in, visit: visit), username: m)
  end
  register(Policy) { |_t, m, ctx| ctx[:factory].create(:policy, title_i18n: { "fr" => m }, body_i18n: { "fr" => m }) }
  register(Signature) { |_t, m, ctx| ctx[:factory].create(:signature, visitor: ctx[:factory].create(:visitor, last_name: m)) }
  register(Task) { |t, m, ctx| ctx[:factory].create(:task, visit: ctx[:factory].create(:visit, site: site_for.call(t, ctx)), label_i18n: { "fr" => m }) }
  register(DailyStat) do |tenant, _m, ctx|
    ctx[:factory].create(:daily_stat, site: ctx[:sites][tenant], visitor_type: ctx[:factory].create(:visitor_type),
                                      host_user: ctx[:factory].create(:user))
  end
  register(ContractorStat) do |tenant, marker, ctx|
    ctx[:factory].create(:contractor_stat, site: ctx[:sites][tenant], visitor_type: ctx[:factory].create(:visitor_type), company: "#{marker} SA")
  end
  register(EmailTemplate) { |_t, m, ctx| ctx[:factory].create(:email_template, intro: "Texte #{m}") }
  register(WatchlistAlert) do |tenant, marker, ctx|
    entry = ctx[:factory].create(:watchlist_entry, last_name: "#{marker}-alerte")
    ctx[:factory].create(:watchlist_alert, watchlist_entry: entry, visitor: ctx[:factory].create(:visitor, last_name: marker))
  end
  register(WatchlistEntry) { |_t, m, ctx| ctx[:factory].create(:watchlist_entry, last_name: m, reason: m) }
  register(Evacuation) { |t, m, ctx| ctx[:factory].create(:evacuation, site: site_for.call(t, ctx), report: { "note" => m }) }
  register(RollCallMark) do |t, m, ctx|
    # Évacuation close : une seule évacuation ouverte par site (index unique) ; l'ouverte est celle du registre Evacuation.
    evacuation = ctx[:factory].create(:evacuation, site: site_for.call(t, ctx), report: { "note" => m }, ended_at: 1.minute.from_now)
    visit = ctx[:factory].create(:visit, site: site_for.call(t, ctx))
    ctx[:factory].create(:roll_call_mark, evacuation: evacuation, check_in: ctx[:factory].create(:check_in, visit: visit), assembly_point: m)
  end
  register(Notification) { |_t, m, ctx| ctx[:factory].create(:notification, template: m, recipient: "#{m.downcase}@exemple.example") }
  register(EvacuationSms) do |t, _m, ctx|
    site = site_for.call(t, ctx)
    visit = ctx[:factory].create(:visit, site: site)
    ctx[:factory].create(:evacuation_sms, evacuation: ctx[:factory].create(:evacuation, site: site, started_at: 1.hour.ago, ended_at: Time.current), # terminée : une seule ouverte par site
                                          check_in: ctx[:factory].create(:check_in, visit: visit, site: site))
  end
  register(ScheduledExport) { |_t, _m, ctx| ctx[:factory].create(:scheduled_export) }
  register(ExportLink) { |_t, _m, ctx| ExportLink.issue!(ctx[:factory].create(:scheduled_export), Date.current - 7, Date.current - 1).first }
  register(InboundInvitation) do |_t, m, ctx|
    ctx[:factory].create(:inbound_invitation, subject: "Réunion #{m}", attendees: [ { "name" => m, "email" => "#{m.downcase}@exemple.example" } ])
  end
  register(RetentionRule) { |_t, _m, ctx| ctx[:factory].create(:retention_rule) }
  register(VisitLink) { |t, m, ctx| ctx[:factory].create(:visit_link, visit: ctx[:factory].create(:visit, site: site_for.call(t, ctx), purpose: m)) }
end

module IsolationDataset
  register(AuditEvent) { |_t, m, _ctx| Seuil::Audit.record("settings.changed", after: { "note" => m }, actor: m) }
end

module IsolationDataset
  register(GroupRoleMapping) { |_t, m, ctx| ctx[:factory].create(:group_role_mapping, group_dn: "cn=#{m},ou=groups,dc=example") }
end

# Connexion unique OIDC (INT-09) : un fournisseur par entité, un domaine prouvé et une identité.
module IsolationDataset
  sso_provider = lambda do |tenant, marker, ctx|
    SsoProvider.find_by(tenant: tenant) ||
      ctx[:factory].create(:sso_provider, issuer: "https://login.#{marker.downcase}-idp.example/v2.0", client_id: "client-#{marker}")
  end
  register(SsoProvider) { |t, m, ctx| sso_provider.call(t, m, ctx) }
  register(SsoDomain) do |t, m, ctx|
    ctx[:factory].create(:sso_domain, sso_provider: sso_provider.call(t, m, ctx), domain: "#{m.downcase}.example", verified_at: Time.current)
  end
  register(SsoIdentity) do |t, m, ctx|
    provider = sso_provider.call(t, m, ctx)
    user = ctx[:factory].create(:user, name: "SSO #{m}", login: "sso-#{m.downcase}@#{m.downcase}.example", source: "sso", ad_guid: nil)
    ctx[:factory].create(:sso_identity, sso_provider: provider, user: user, subject_digest: SsoIdentity.digest(provider.issuer, "sub-#{m}"))
  end
end
