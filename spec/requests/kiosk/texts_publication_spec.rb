# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 et 18 (G1, décision d'Axionyx du 02/12 21h52), KIO-05, KIO-12, RGPD-03. Part
# « texts » : modifier un texte ou un règlement SANS publier ne change RIEN pour le visiteur (tablette, arrivée signée,
# poste d'accueil, lien) ; « Publier » le fait. Une version de règlement publiée ne se modifie plus sur place.
RSpec.describe "Kiosque : textes publiés (part « texts »)", :roles do
  let(:acme) { create(:tenant, :acme, privacy_text: { "fr" => "Données gardées 30 jours." }) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let!(:internal) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, body_i18n: { "fr" => "Casque v1" }) } }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }
  let(:identity) { { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } }
  let(:doc) { ->(text) { { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] } ] } } }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Gilet v1" })
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v1" }, "instructions" => { "fr" => "Attendez v1" },
                                                "waiting_area" => { "fr" => "Salle v1" } })
      visitor_type.update!(safety_text_i18n: { "fr" => "Consigne v1" }, send_policy: true, send_safety_docs: true)
      visitor_type.safety_video.attach(io: StringIO.new("video v1"), filename: "consignes.mp4", content_type: "video/mp4")
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def state_tenant
    get "/kiosk/state"
    response.parsed_body["tenants"].sole
  end

  def pending = post("/kiosk/policies", params: { tenant: acme.public_id, answers: identity }).then { response.parsed_body["policies"] }

  def visible
    tenant = state_tenant
    { welcome: tenant.dig("theme", "texts", "welcome", "fr"), instructions: tenant.dig("site_texts", "instructions", "fr"),
      privacy: tenant.dig("privacy", "fr"), policies: pending.map { |p| [ p["kind"], p["version"] ] } }
  end

  def edit_everything!
    with_tenant(acme) do
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue v2" }, "instructions" => { "fr" => "Attendez v2" },
                                                "waiting_area" => { "fr" => "Salle v2" } }, "policy_kinds" => %w[internal])
      site.update!(entrances: site.entrances.map { |e| e.merge("waiting_area_i18n" => { "fr" => "Hall v2" }) })
      visitor_type.safety_video.attach(io: StringIO.new("video v2"), filename: "consignes.mp4", content_type: "video/mp4")
      acme.update!(privacy_text: { "fr" => "Données gardées 7 jours." })
      visitor_type.update!(safety_text_i18n: { "fr" => "Consigne v2" })
      internal.revise!(body_doc_i18n: { "fr" => doc.("Casque v2") })
    end
  end

  it "sans aucune publication, la tablette lit les textes directement (comme avant)" do
    expect(visible).to eq(welcome: "Bienvenue v1", instructions: "Attendez v1", privacy: "Données gardées 30 jours.",
                          policies: [ [ "internal", 1 ], [ "safety", 1 ] ])
  end

  it "modifier sans publier ne change RIEN pour le visiteur ; publier, si" do # rubocop:disable RSpec/MultipleExpectations, RSpec/ExampleLength -- un seul geste, de bout en bout
    KioskPublication.publish!(site_tenant, author: nil)
    published = visible
    edit_everything!
    expect(visible).to eq(published)
    with_tenant(acme) do
      expect(PolicySigning.pending(site_tenant, nil).map(&:version)).to eq([ 1, 1 ]) # poste d'accueil et lien : idem
      expect(TextsPart.safety_text(visitor_type, site_tenant, "fr")).to eq("Consigne v1")
    end
    # Arrivée signée sur ce que la tablette montre (version publiée), alors qu'une version 2 est enregistrée.
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: identity, signature: png, policies: pending.map { |p| { id: p["id"], version: p["version"] } },
                                       safety_viewed: true }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { Signature.joins(:policy).where(policies: { kind: "internal" }).sole.policy_version }).to eq(1)
    expect(response.parsed_body["waiting_area"]).to eq("Salle v1") # T-B1 : ni le lieu du site, ni celui de l'entrée enregistrés
    with_tenant(acme) do
      expect(CheckIn.sole.waiting_area("fr")).to eq("Salle v1") # e-mail et Teams à l'hôte : même règle
      docs = visitor_type.invitation_documents(site_tenant) # T-M1 : l'invitation joint ce que le visiteur signera
      expect(docs[:policies].map { |p| [ p.kind, p.version ] }).to eq([ [ "internal", 1 ], [ "safety", 1 ] ]) # t1 : types publiés
      expect(TextsPart.safety_video(visitor_type, site_tenant).download).to eq("video v1") # T-M3 : vidéo publiée, gardée
    end

    KioskPublication.publish!(site_tenant, author: nil)
    after = visible
    expect(after.except(:policies)).to eq(welcome: "Bienvenue v2", instructions: "Attendez v2", privacy: "Données gardées 7 jours.")
    expect(after[:policies].to_h["internal"]).to eq(2)
    with_tenant(acme) do
      expect(TextsPart.safety_text(visitor_type, site_tenant, "fr")).to eq("Consigne v2")
      expect(TextsPart.safety_video(visitor_type, site_tenant).download).to eq("video v2")
      expect(TextsPart.waiting_area(site_tenant, site.entrances.first["key"], "fr")).to eq("Hall v2")
      expect(visitor_type.invitation_documents(site_tenant)[:policies].map(&:kind)).to eq(%w[internal])
    end
  end

  # Revue de 09c653d7, g3 : la balise <video> n'envoie pas X-Seuil-Release ; l'adresse de la vidéo porte la version du
  # visiteur, et une publication faite pendant son parcours ne change pas la vidéo qu'il regarde.
  it "la vidéo servie est celle de la version du visiteur, portée par son adresse" do
    with_tenant(acme) { visitor_type.update!(flow: visitor_type.flow.insert(visitor_type.flow.index("summary"), "safety"), safety_frequency: "every") unless visitor_type.flow.include?("safety") }
    # Assemblage V2 : le parcours servi est le brouillon de parcours d'E6 (Journey::), pas la colonne flow ; il la suit ici.
    with_tenant(acme) { JourneyVersion.sync_legacy_draft!(visitor_type) }
    first = KioskPublication.publish!(site_tenant, author: nil)
    with_tenant(acme) { visitor_type.safety_video.attach(io: StringIO.new("video v2"), filename: "consignes.mp4", content_type: "video/mp4") }
    KioskPublication.publish!(site_tenant, author: nil)
    post "/kiosk/safety", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id }, headers: { "X-Seuil-Release" => first.public_id }
    url = response.parsed_body["video"]
    expect(url).to include("release=#{first.public_id}")
    get url # sans en-tête, comme la balise <video>
    expect(response.body).to eq("video v1")
    get "/kiosk/safety/video", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id }
    expect(response.body).to eq("video v2") # sans version : la version en service
  end

  # Regeste de b9a5938b, arbitrage (a) d'Axionyx (03/12, DECISIONS 01h08) : supprimer un type est un BROUILLON. Un
  # parcours ouvert lit encore la vidéo de la version publiée (jamais un 404) ; après Publier, la version n'a plus ce type.
  it "type supprimé : le parcours ouvert lit sa vidéo publiée (200) ; Publier la retire" do
    with_tenant(acme) { visitor_type.update!(flow: visitor_type.flow.insert(visitor_type.flow.index("summary"), "safety"), safety_frequency: "every") unless visitor_type.flow.include?("safety") }
    # Assemblage V2 : le parcours servi est le brouillon de parcours d'E6 (Journey::), pas la colonne flow ; il la suit ici.
    with_tenant(acme) { JourneyVersion.sync_legacy_draft!(visitor_type) }
    KioskPublication.publish!(site_tenant, author: nil)
    post "/kiosk/safety", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id }
    url = response.parsed_body["video"]
    with_tenant(acme) { visitor_type.destroy! }
    get url
    expect([ response.status, response.body ]).to eq([ 200, "video v1" ])
    KioskPublication.publish!(site_tenant, author: nil)
    get "/kiosk/safety/video", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id }
    expect(response).to have_http_status(:not_found)
  end

  # Carte d'intégration d'Axionyx (02/12 23h40, a) : les appels d'avant la V2 (lots A et 14, sans site_tenant) donnent
  # le même résultat que l'appel avec le site : la version publiée en vigueur.
  it "SafetyBriefing : ancien appel sans site = même résultat (version publiée)" do
    with_tenant(acme) { visitor_type.update!(flow: visitor_type.flow.insert(visitor_type.flow.index("summary"), "safety"), safety_frequency: "every") unless visitor_type.flow.include?("safety") }
    # Assemblage V2 : le parcours servi est le brouillon de parcours d'E6 (Journey::), pas la colonne flow ; il la suit ici.
    with_tenant(acme) { JourneyVersion.sync_legacy_draft!(visitor_type) }
    KioskPublication.publish!(site_tenant, author: nil)
    edit_everything!
    with_tenant(acme) do
      new_call = [ SafetyBriefing.due?(visitor_type, nil, site_tenant: site_tenant), SafetyBriefing.present(visitor_type, video_url: "/v", site_tenant: site_tenant) ]
      old_on_kiosk = Current.set(kiosk: kiosk) { [ SafetyBriefing.due?(visitor_type, nil), SafetyBriefing.present(visitor_type, video_url: "/v") ] }
      old_elsewhere = [ SafetyBriefing.due?(visitor_type, nil), SafetyBriefing.present(visitor_type, video_url: "/v") ]
      expect([ old_on_kiosk, old_elsewhere ]).to eq([ new_call, new_call ])
      expect(new_call.last[:text]).to eq("Consigne v1")
    end
  end

  it "l'aperçu du parcours (ADM-08) montre le brouillon, jamais la version publiée" do
    KioskPublication.publish!(site_tenant, author: nil)
    edit_everything!
    allow(Current).to receive(:preview?).and_return(true)
    expect(TextsPart.site_text(site_tenant, :welcome, "fr")).to eq("Bienvenue v2")
  end

  it "une version de règlement publiée, jamais signée, ne se modifie plus sur place : elle donne la suivante" do
    with_tenant(acme) do
      expect(internal.revise!(validity_days: 10)).to eq(internal) # avant publication : sur place
      KioskPublication.publish!(site_tenant, author: nil)
      successor = internal.reload.revise!(validity_days: 20)
      expect(successor.version).to eq(2)
      expect(internal.reload.validity_days).to eq(10)
      expect { internal.update!(validity_days: 5) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    end
  end
end
