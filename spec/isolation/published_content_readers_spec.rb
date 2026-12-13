# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 points 15 et 18 (G1 ; décision d'Axionyx du 02/12 21h52 « en vigueur pour les visiteurs =
# publié, partout » ; revues de b039526e et de 09c653d7, G-M1). Garde À L'EXÉCUTION : chaque lecteur d'un contenu montré
# aux visiteurs (tablette, poste d'accueil, lien de signature, invitation, page de confidentialité, vidéo, e-mail et
# Teams à l'hôte, avis de colis) est APPELÉ après « brouillon modifié partout, non publié » : son rendu doit être
# identique au rendu publié ; puis, publié, il doit changer (preuve qu'il lit bien ce contenu). Pendant ces appels, un
# traceur relève chaque lecture d'un accesseur de brouillon et la méthode de l'application qui l'a faite : hors de la
# liste blanche PAR MÉTHODE ci-dessous (justifiée), la spec échoue. Un nouveau lecteur se déclare dans `readers`.
RSpec.describe "Contenu visiteur : lu seulement dans la version publiée (à l'exécution)", :midday, :roles, type: :request do
  let(:acme) { create(:tenant, :acme, privacy_text: { "fr" => "Données gardées 30 jours." }) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:entrance) { site.entrance_list.first["key"] }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "contractor") } }
  let(:host) { with_tenant(acme) { create(:user, name: "Hôte Acme") } }
  # Invitation, lien de signature, poste d'accueil : une participation du jour, jamais arrivée.
  let(:participation) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: type, host_user: host, scheduled_at: 1.hour.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@fission.example"))
    end
  end
  let(:check_in) { with_tenant(acme) { create(:check_in, visit: participation.visit, visitor: participation.visitor, site: site, entrance_key: entrance) } }
  let(:parcel) { with_tenant(acme) { create(:parcel, site: site, recipient_user: host) } }

  # Un lien neuf à chaque lecture : l'invitation en émet un autre, qui remplace le précédent.
  def link_token = with_tenant(acme) { VisitLink.issue!(visit: participation.visit, purpose: "sign", visitor: participation.visitor).last }

  # Accesseurs du BROUILLON d'un contenu visiteur (classe → méthodes d'instance ; « self. » pour une méthode de classe).
  def draft_accessors
    { Tenant => %i[privacy privacy_text], SiteSettings => %i[text texts policy_kinds],
      VisitorType => %i[safety_text safety_text_i18n safety_video], Site => %i[entrance_waiting_area],
      Policy => %i[self.active self.current_for] }
  end

  # Méthodes de l'application autorisées à lire le brouillon pendant un parcours visiteur, et pourquoi.
  # Méthodes de l'application autorisées à lire le brouillon pendant un parcours visiteur, et pourquoi. Revue de
  # a0c7e2ba (h1, h2) : plus aucune méthode de structure (SiteSettings#to_h, Site#entrance…) n'y figure ; la lecture
  # brute d'une clé (colonne, JSON, to_h) est l'affaire de l'analyse statique (published_content_static_spec.rb).
  def allowed_methods
    {
      "TextsPart.draft_json" => "preview (Studio) et freeze! (publication) : lit le brouillon pour le figer, jamais pour un visiteur",
      "TextsPart.privacy_texts" => "aide de draft_json",
      "TextsPart.safety_texts" => "aide de draft_json",
      "SiteTenant#theme" => "thème brut (couleurs, logo) ; to_h des réglages lit aussi textes et types, que KioskConfiguration " \
                           "et ThemesController remplacent par la part publiée : rendu identique prouvé ci-dessous"
    }
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      create(:policy, kind: "internal", version: 1, active: true, body_i18n: { "fr" => "Casque v1" })
      safety = create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Gilet v1" })
      safety.document.attach(io: StringIO.new(pdf("securite v1")), filename: "securite.pdf", content_type: "application/pdf")
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v1" }, "instructions" => { "fr" => "Attendez v1" },
                                                "waiting_area" => { "fr" => "Salle v1" }, "farewell" => { "fr" => "Au revoir v1" } })
      site.update!(entrances: site.entrance_list.map { |e| e.merge("waiting_area_i18n" => { "fr" => "Hall v1" }) })
      flow = type.flow.include?("safety") ? type.flow : type.flow.insert(type.flow.index("summary"), "safety")
      type.update!(flow: flow, safety_text_i18n: { "fr" => "Consigne v1" }, safety_frequency: "every", send_policy: true, send_safety_docs: true)
      JourneyVersion.sync_legacy_draft!(type) # assemblage V2 : le parcours servi suit le brouillon d'E6, pas la colonne flow
      type.safety_video.attach(io: StringIO.new("video v1"), filename: "consignes.mp4", content_type: "video/mp4")
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    sign_in("a.martin") # poste d'accueil (même session de test que la tablette : cookies distincts)
    [ participation, check_in, parcel ] # créés AVANT la première publication
  end

  # Le brouillon est modifié PARTOUT où un visiteur lit quelque chose.
  def edit_everything!
    with_tenant(acme) do
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v2" }, "instructions" => { "fr" => "Attendez v2" },
                                                "waiting_area" => { "fr" => "Salle v2" }, "farewell" => { "fr" => "Au revoir v2" } },
                                   "policy_kinds" => %w[internal])
      site.reload.update!(entrances: site.entrance_list.map { |e| e.merge("waiting_area_i18n" => { "fr" => "Hall v2" }) })
      acme.update!(privacy_text: { "fr" => "Données gardées 7 jours." })
      type.reload.update!(safety_text_i18n: { "fr" => "Consigne v2" })
      type.safety_video.attach(io: StringIO.new("video v2"), filename: "consignes.mp4", content_type: "video/mp4")
      Policy.find_by!(kind: "internal", active: true).revise!(body_doc_i18n: { "fr" => doc("Casque v2") })
    end
  end

  def png = "data:image/png;base64,#{Base64.strict_encode64(signature_png)}"
  def doc(text) = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] } ] }
  def pdf(text) = "%PDF-1.4\n% #{text}\n%%EOF\n"

  # Ce que le visiteur reçoit, sans ce qui varie d'un appel à l'autre (jetons, nonces, heure du serveur).
  def scrub(value)
    case value
    when Hash then value.except("server_time", "csrf", "remote_token").transform_values { |v| scrub(v) }
    when Array then value.map { |v| scrub(v) }
    when String
      value.gsub(/nonce="[^"]*"|<meta name="(csp-nonce|csrf-token|csrf-param)" content="[^"]*"|name="authenticity_token" value="[^"]*"|v=[0-9a-f]{8}/, "")
           .gsub(%r{/visit/(?!privacy)[A-Za-z0-9_.=%-]{20,}}, "/visit/JETON").gsub(/token=[A-Za-z0-9_.=%-]{20,}/, "token=JETON")
           .gsub(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d+Z/, "HEURE") # échéance d'un lien émis à la lecture
    else value
    end
  end

  def mail_text(message)
    parts = message.parts.flat_map { |p| p.multipart? ? p.parts : [ p ] }
    { body: parts.select { |p| %w[text/plain text/html].include?(p.mime_type) }.map { |p| scrub(p.decoded.gsub(/\r/, "")) },
      attachments: message.attachments.reject { |a| a.filename.end_with?(".ics", ".png") }
                          .map { |a| [ a.filename, a.mime_type == "application/pdf" && a.filename.start_with?("securite") ? a.decoded : PDF::Reader.new(StringIO.new(a.decoded)).pages.map(&:text).join ] } }
  end

  def kiosk_post(path, params) = post(path, params: params).then { scrub(response.parsed_body) }

  # Chaque lecteur de contenu visiteur, par la voie qu'emprunte le visiteur ; nom = méthode lue.
  def readers # rubocop:disable Metrics/MethodLength -- un inventaire
    {
      "KioskApp::HomeController#state" => -> { get("/kiosk/state").then { scrub(response.parsed_body["tenants"]) } },
      "KioskApp::ThemesController#show" => -> { get("/kiosk/theme", params: { tenant: acme.public_id }).then { scrub(response.parsed_body) } },
      "KioskApp::PoliciesController#pending" => -> { kiosk_post("/kiosk/policies", tenant: acme.public_id, answers: { first_name: "Ada", last_name: "Byron" }) },
      "KioskApp::SafetyController#show" => -> { kiosk_post("/kiosk/safety", tenant: acme.public_id, visitor_type: type.public_id) },
      "KioskApp::SafetyController#video" => -> { get("/kiosk/safety/video", params: { tenant: acme.public_id, visitor_type: type.public_id }).then { response.body } },
      "KioskApp::CheckInsController#create (récapitulatif)" => lambda {
        pending = post("/kiosk/policies", params: { tenant: acme.public_id }).then { response.parsed_body["policies"] }
        post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                           answers: { first_name: "Léo", last_name: "Arrivée #{SecureRandom.hex(3)}", company: "Globex SA" }, signature: png,
                                           policies: pending.map { |p| { id: p["id"], version: p["version"] } }, safety_viewed: true,
                                           tasks: type.task_templates.each_index.map { |i| "t#{i}" } }
        body = response.parsed_body
        scrub(response.status == 201 ? body.slice("waiting_area", "instructions", "badge_instructions", "farewell") : body).merge("status" => response.status)
      },
      "App::CheckInsController#create (poste d'accueil, règlements à signer)" => lambda {
        post "/app/check_ins", params: { site: site.public_id, participation: participation.public_id }, as: :json
        scrub(response.parsed_body).merge("status" => response.status)
      },
      "Guest::LinksController#show (lien de signature)" => -> { get("/visit/#{link_token}").then { scrub(response.body) } },
      "Guest::PrivacyController#show (?site=)" => -> { get("/visit/privacy/#{acme.public_id}", params: { site: site.public_id }).then { scrub(response.body) } },
      "Guest::PrivacyController#show (sans site)" => -> { get("/visit/privacy/#{acme.public_id}").then { scrub(response.body) } },
      "VisitorMailer#invitation" => -> { with_tenant(acme) { mail_text(VisitorMailer.with(visit_visitor: participation).invitation.message) } },
      "HostMailer#visitor_arrived" => -> { with_tenant(acme) { mail_text(HostMailer.with(check_in: check_in.reload).visitor_arrived.message) } },
      "TeamsText.render" => -> { with_tenant(acme) { TeamsText.render("teams.visitor_arrived", { check_in: check_in.reload }, locale: :fr) } },
      "ParcelMailer#parcel_received" => -> { with_tenant(acme) { mail_text(ParcelMailer.with(parcel: parcel).parcel_received.message) } },
      "PolicySigning.pending" => -> { with_tenant(acme) { PolicySigning.pending(site_tenant, nil).map { |p| [ p.kind, p.version ] } } }
    }
  end

  def call_all = readers.transform_values(&:call)

  def first_difference(a, b)
    a, b = a.inspect, b.inspect
    i = (0...[ a.size, b.size ].min).find { |k| a[k] != b[k] } || [ a.size, b.size ].min
    "publié …#{a[[ i - 80, 0 ].max, 200]}… / vu …#{b[[ i - 80, 0 ].max, 200]}…"
  end

  # Appelle tous les lecteurs en relevant chaque lecture d'un accesseur de brouillon : [rendus, {accesseur => [appelants]}].
  def traced_call_all
    targets = draft_accessors.flat_map do |klass, names|
      names.map { |n| n.start_with?("self.") ? [ klass.singleton_class, n.to_s.delete_prefix("self.").to_sym ] : [ klass, n ] }
    end
    seen = Hash.new { |h, k| h[k] = Set.new }
    trace = TracePoint.new(:call) do |tp|
      owner = targets.find { |klass, name| tp.method_id == name && (klass.singleton_class? ? tp.self == klass.attached_object : tp.self.is_a?(klass)) }
      next unless owner

      own_file = Rails.root.join("app/models/#{owner[0].to_s.sub(/\A#<Class:(.*)>\z/, '\1').underscore}.rb").to_s
      label = ->(l) { l.label.sub(/\Ablock (\(\d+ levels\) )?in /, "") }
      frames = caller_locations(2, 60)
      # Appelant direct dans la liste blanche (méthode de structure du modèle lui-même) ; sinon la méthode de
      # l'application la plus proche hors du fichier de l'accesseur.
      direct = frames.find { |l| l.path.start_with?(app_dir) }
      frame = direct && allowed_methods.key?(label.(direct)) ? direct : frames.find { |l| l.path.start_with?(app_dir) && l.path != own_file }
      name = owner[0].singleton_class? ? "#{owner[0].attached_object.name}.#{owner[1]}" : "#{owner[0]}##{owner[1]}"
      seen[name] << (frame ? label.(frame) : "(hors app)")
    end
    outputs = trace.enable { block_given? ? yield : call_all }
    [ outputs, seen ]
  end

  def app_dir = "#{Rails.root.join("app")}/"

  it "chaque lecteur rend la version publiée tant que le brouillon n'est pas publié, puis la nouvelle ; aucune lecture de brouillon hors liste blanche" do # rubocop:disable RSpec/MultipleExpectations, RSpec/ExampleLength -- un seul geste, de bout en bout
    KioskPublication.publish!(site_tenant, author: nil)
    published = call_all
    expect(published.values).to all(be_present)
    counts = -> { with_tenant(acme) { [ Policy.count, KioskRelease.count, ActiveStorage::Blob.count ] } }

    edit_everything!
    before_reads = counts.call
    unpublished, draft_reads = traced_call_all
    changed = readers.keys.reject { |name| unpublished[name] == published[name] }
    expect(changed).to eq([]), "Lecteurs qui montrent le brouillon non publié :\n#{changed.map { |n| "#{n} : #{first_difference(published[n], unpublished[n])}" }.join("\n")}"
    offenders = draft_reads.transform_values { |callers| callers.reject { |c| allowed_methods.key?(c) } }.reject { |_, c| c.empty? }
    expect(offenders).to eq({}), "Lectures du brouillon hors liste blanche (méthode appelante) : #{offenders.transform_values(&:to_a).inspect}"
    # Lire (tablette, Studio, e-mails) ne crée jamais de version (DECISIONS 23h03 : preview = lecture pure).
    expect(counts.call.first(2)).to eq(before_reads.first(2))

    KioskPublication.publish!(site_tenant, author: nil)
    republished = call_all
    same = readers.keys.select { |name| republished[name] == published[name] }
    expect(same).to eq([]), "Lecteurs que la publication ne change pas (ils ne lisent pas le contenu publié) : #{same.inspect}"
  end

  it "le traceur relève une lecture de brouillon et la méthode qui l'a faite (contrôle du traceur)" do
    _, reads = traced_call_all do
      with_tenant(acme) { [ TextsPart.snapshot(site_tenant), acme.privacy(:fr), site_tenant.site_settings.text(:welcome, "fr") ] }
    end
    expect(reads.transform_values(&:to_a)).to include("Tenant#privacy" => [ "(hors app)" ], "SiteSettings#text" => [ "(hors app)" ],
                                                      "Tenant#privacy_text" => include("TextsPart.privacy_texts"))
    _, more = traced_call_all do
      with_tenant(acme) { [ Policy.active.to_a, type.safety_video.attached?, site.entrance_waiting_area(entrance), site_tenant.site_settings.policy_kinds ] }
    end
    expect(more.keys).to include("Policy.active", "VisitorType#safety_video", "Site#entrance_waiting_area", "SiteSettings#policy_kinds")
  end

  # Revue de 09c653d7, g1 : une entrée sans clé (ou qui n'est pas un objet) n'entre jamais dans l'instantané.
  it "l'instantané ne fige que les entrées valides du site" do
    valid = site.entrance_list.first
    site.update_column(:entrances, [ valid, { "name_i18n" => { "fr" => "Sans clé" }, "waiting_area_i18n" => { "fr" => "Nulle part" } }, "texte", nil ])
    entrances = with_tenant(acme) { TextsPart.snapshot(site_tenant)["entrances"] }
    expect(entrances).to eq(valid["key"] => { "fr" => "Hall v1" })
  end

  it "la liste blanche ne garde que des méthodes qui existent" do
    missing = allowed_methods.keys.reject do |label|
      klass, sep, name = label.rpartition(/[#.]/)
      owner = sep == "." ? klass.constantize.singleton_class : klass.constantize
      owner.method_defined?(name) || owner.private_method_defined?(name)
    end
    expect(missing).to eq([])
  end
end
