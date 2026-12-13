# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 E1/P4 (brouillon de la mise en page enregistré dans l'entité, garde-fous du serveur), V2-18 E1
# (enregistrer ne change rien sur une tablette ouverte : la part « appearance » n'atteint la tablette qu'à la
# publication), P7 (journal) ; contrôle de code F-M2 (F branchée : route et part).
RSpec.describe "Mise en page de la tablette : brouillon et part publiée (V2-17)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    sign_in("b.keller")
  end

  def draft = (get("/app/admin/kiosk_layout", params: { site: site.public_id }) && response.parsed_body)

  def tablet_appearance
    get "/kiosk/state"
    response.parsed_body["tenants"].sole["appearance"]
  end

  def save(document, lock_version)
    patch "/app/admin/kiosk_layout", params: { site: site.public_id, document: document, lock_version: lock_version }.to_json,
                                     headers: { "CONTENT_TYPE" => "application/json" }
  end

  it "enregistre le brouillon sans rien changer sur la tablette ; la publication le lui apporte" do
    first = draft
    expect(first).to include("saved" => false, "lock_version" => nil, "problems" => [])
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    published = tablet_appearance
    expect(published["layout"]).to eq(first["document"])

    changed = first["document"].deep_dup
    changed["theme"]["primary"] = "#ffd100" # couleur de marque claire : jamais refusée (décision 20h12)
    save(changed, nil)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("saved" => true, "lock_version" => 0)
    expect(response.parsed_body["variants"]["primary_light"]).to eq("#b09000")
    expect(tablet_appearance).to eq(published) # G1 : enregistrer ne change rien sur la tablette

    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    expect(tablet_appearance).to include("primary_light" => "#b09000",
                                         "layout" => hash_including("theme" => hash_including("primary" => "#ffd100")))
    actions = with_tenant(acme) { AuditEvent.where("action LIKE 'kiosk_layout.%'").pluck(:action) }
    expect(actions).to eq(%w[kiosk_layout.updated])
  end

  it "refuse un document qui casserait la tablette (action d'arrivée absente en portrait) et dit pourquoi, sans rien écrire" do
    document = draft["document"].deep_dup
    document["orientations"]["portrait"]["zones"]["main"] -= [ "actions" ]
    save(document, nil)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["problems"]).to include("missing_required:portrait:actions")
    expect(with_tenant(acme) { KioskLayout.count }).to eq(0)
  end

  it "refuse un enregistrement fait sur un brouillon périmé (409 : qui, quand) sans écraser l'autre" do
    document = draft["document"]
    save(document.merge("theme" => document["theme"].merge("radius" => "l")), nil)
    save(document.merge("theme" => document["theme"].merge("radius" => "s")), nil) # lu avant le 1er enregistrement
    expect(response).to have_http_status(:conflict)
    # Forme commune du 409 (décision 23h03) : qui et quand, rien d'écrit.
    body = response.parsed_body
    expect(body.keys).to contain_exactly("error", "modified_by", "modified_at")
    expect(body).to include("error" => "stale", "modified_by" => be_present)
    layout = with_tenant(acme) { KioskLayout.sole }
    expect(Time.iso8601(body["modified_at"]).to_i).to eq(layout.updated_at.to_i)
    expect(layout.document["theme"]["radius"]).to eq("l")
    save(document.merge("theme" => document["theme"].merge("radius" => "s")), 0)
    expect(response).to have_http_status(:ok)
  end

  it "bloque la publication tant que le brouillon a un problème, avec un message lisible" do
    with_tenant(acme) do
      layout = KioskLayout.draft_for(site.site_tenant_for(acme)).tap(&:save!)
      # Brouillon devenu invalide hors de l'écran (règle durcie depuis son enregistrement) : écrit sans validation.
      layout.update_column(:document, layout.document.merge("theme" => layout.document["theme"].merge("primary_dark" => "#000000")))
    end
    post "/app/admin/kiosk_releases", params: { site: site.public_id, when: "now" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["problems"]["appearance"]).to eq([ "Contraste insuffisant (primary_dark) : choisissez une couleur conforme." ])
  end

  # Revue de G 235a6e23 (g-M1, décision Axionyx 02h24) : l'éditeur lit la couleur des RÉGLAGES ; un document relu avant
  # un changement de la fiche et renvoyé tel quel ne remet jamais l'ancienne couleur.
  describe "couleur de marque : une source, les réglages" do
    let(:site_tenant) { site.site_tenant_for(acme) }

    def save_read(body)
      patch "/app/admin/kiosk_layout", params: { site: site.public_id, document: body["document"], lock_version: body["lock_version"],
                                                 read_primary: body["read_primary"] }.to_json,
                                       headers: { "CONTENT_TYPE" => "application/json" }
    end

    it "fiche → GET → fiche changée → PUT du document reçu : couleur de la fiche intacte" do
      with_tenant(acme) { KioskLayout.draft_for(site_tenant).tap(&:save!) } # mise en page déjà enregistrée
      site_tenant.reload.update_settings!("colors" => { "primary" => "#1d4ed8" })
      read = draft
      expect(read["document"]["theme"]["primary"]).to eq("#1d4ed8")
      expect(read["read_primary"]).to eq("#1d4ed8")
      site_tenant.reload.update_settings!("colors" => { "primary" => "#b45309" }) # changée sur la fiche entre-temps
      read["document"]["theme"]["radius"] = "l" # l'éditeur déplace ou règle autre chose
      save_read(read)
      expect(response).to have_http_status(:ok)
      expect(site_tenant.reload.theme[:colors]["primary"]).to eq("#b45309")
      expect(response.parsed_body["document"]["theme"]).to include("primary" => "#b45309", "radius" => "l")
    end

    it "couleur changée dans l'éditeur : écrite aux réglages (brouillon), journalisée comme réglage, variantes d'avant effacées" do
      with_tenant(acme) do
        layout = KioskLayout.draft_for(site_tenant)
        layout.update!(document: layout.document.merge("theme" => layout.document["theme"].merge("primary_light" => "#123456")))
      end
      read = draft
      read["document"]["theme"] = read["document"]["theme"].except("primary_light").merge("primary" => "#7a1f3d")
      save_read(read)
      expect(response).to have_http_status(:ok)
      expect(site_tenant.reload.theme[:colors]["primary"]).to eq("#7a1f3d")
      with_tenant(acme) do
        expect(AuditEvent.where(action: "site_tenant.updated").last.after_data).to include("fields" => [ "colors" ])
        expect(KioskLayout.sole.document["theme"]).not_to have_key("primary_light")
      end
    end

    it "couleur changée sur la fiche : variante choisie à la main effacée du brouillon (revue g1)" do
      with_tenant(acme) do
        layout = KioskLayout.draft_for(site_tenant)
        layout.update!(document: layout.document.merge("theme" => layout.document["theme"].merge("primary_light" => "#123456")))
      end
      site_tenant.reload.update_settings!("colors" => { "primary" => "#7a1f3d" })
      expect(with_tenant(acme) { KioskLayout.sole.document["theme"] }).not_to have_key("primary_light")
      expect(draft["variants"]["primary_light"]).to eq("#7a1f3d")
    end
  end
end
