# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Back-office : entité et sites (ADM-01, ADM-02, ADM-03)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:acme_hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:hall) { create(:site, name: "Hall commun", tenants: [ globex, acme ]) } # Globex principale
  let!(:globex_hq) { create(:site, name: "Globex — siège", tenants: [ globex ]) }
  let(:pdf) { Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4\n%fictif\n"), "application/pdf", original_filename: "acces.pdf") }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def audit_actions
    with_tenant(acme) { AuditEvent.pluck(:action) }
  end

  describe "ADM-01 : paramètres de l'entité" do
    it "montre et modifie les langues et le texte de confidentialité de l'entité courante seulement" do
      sign_in("b.keller")
      get "/app/admin/tenant"
      expect(response.parsed_body["tenant"]).to include("name" => "Acme SA", "locales" => %w[fr de en])

      patch "/app/admin/tenant", params: { tenant: { locales: %w[fr de], default_locale: "de", privacy_text: { fr: "Données traitées par Acme." } } }
      expect(response).to have_http_status(:ok)
      expect(acme.reload.locales).to eq(%w[fr de])
      expect(acme.privacy_text).to eq("fr" => "Données traitées par Acme.") # brouillon enregistré
      # Point 18 de la V2 (lot 3) : le texte servi aux visiteurs (Tenant#privacy) est celui de la version PUBLIÉE.
      with_tenant(acme) { acme.site_tenants.each { |site_tenant| KioskPublication.publish!(site_tenant, author: nil) } }
      expect(acme.privacy("en")).to be_nil
      expect(acme.privacy("fr")).to eq("Données traitées par Acme.")
      expect(globex.reload.locales).to eq(%w[fr de en])
      expect(audit_actions).to include("tenant.updated")
    end

    it "refuse une langue par défaut absente des langues proposées (422 traduit)" do
      sign_in("b.keller")
      patch "/app/admin/tenant", params: { tenant: { locales: %w[fr], default_locale: "en" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"].join).to include("Langues")
    end
  end

  describe "refus de rôle sur chaque route de paramétrage (réception : pas de settings.manage)" do
    {
      "GET /app/admin/tenant" => [ :get, "/app/admin/tenant", {} ],
      "PATCH /app/admin/tenant" => [ :patch, "/app/admin/tenant", { tenant: { default_locale: "de" } } ],
      "GET /app/admin/sites" => [ :get, "/app/admin/sites", {} ],
      "POST /app/admin/sites" => [ :post, "/app/admin/sites", { site: { name: "X", time_zone: "Europe/Zurich" } } ],
      "GET /app/admin/sites/:id" => [ :get, :site, {} ],
      "PATCH /app/admin/sites/:id" => [ :patch, :site, { site: { name: "Piraté" } } ],
      "DELETE /app/admin/sites/:id" => [ :delete, :site, {} ],
      "GET /app/admin/sites/:id/plan" => [ :get, :plan, { kind: "access_plan" } ],
      "GET /app/admin/hosts" => [ :get, "/app/admin/hosts", { q: "fav" } ]
    }.each do |label, (verb, path, params)|
      it "#{label} → refusé à la réception, sans effet" do
        sign_in("a.martin")
        path = { site: "/app/admin/sites/#{acme_hq.public_id}", plan: "/app/admin/sites/#{acme_hq.public_id}/plan" }.fetch(path, path)
        public_send(verb, path, params: params)
        # Le site d'Acme est hors de la portée de la réception : 404 neutre ou 403, jamais 2xx.
        expect(response.status).to be_in([ 403, 404 ]), "#{label} → #{response.status}"
        expect(acme_hq.reload.name).to eq("Acme — siège")
        expect(Site.count).to eq(3)
        expect(acme.reload.default_locale).to eq("fr")
      end
    end

    it "répond 403 (et non une liste vide) à la liste des sites" do
      sign_in("a.martin")
      get "/app/admin/sites"
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "robustesse des paramètres" do
    it "répond 400, jamais 500, à une valeur scalaire à la place d'un objet" do
      sign_in("b.keller")
      patch "/app/admin/sites/#{acme_hq.public_id}", params: { settings: "x" }
      expect(response).to have_http_status(:bad_request)
      patch "/app/admin/sites/#{acme_hq.public_id}", params: { site: "x" }
      expect(response).to have_http_status(:bad_request)
      patch "/app/admin/tenant", params: { tenant: "x" }
      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "ADM-02 : sites et site partagé" do
    it "liste les sites de l'entité, signale le site partagé sans nommer l'autre entité" do
      sign_in("b.keller")
      get "/app/admin/sites"
      sites = response.parsed_body["sites"]
      expect(sites.map { |s| s["name"] }).to eq([ "Acme — siège", "Hall commun" ])
      expect(sites.find { |s| s["name"] == "Hall commun" }).to include("shared" => true, "managed" => false)
      expect(response.body).not_to include("Globex")
    end

    it "crée un site rattaché à l'entité (principale) et le journalise" do
      sign_in("b.keller")
      post "/app/admin/sites", params: { site: { name: "Acme — entrepôt", time_zone: "Europe/Zurich", address: "Rue Fictive 9" },
                                         settings: { default_site: true } }
      expect(response).to have_http_status(:created)
      site = Site.find_by!(public_id: response.parsed_body.dig("site", "public_id"))
      expect(site.tenants).to eq([ acme ])
      expect(site.site_tenants.first.primary).to be(true)
      expect(response.parsed_body.dig("site", "default_site")).to be(true)
      expect(audit_actions).to include("site.created", "site_tenant.updated")
    end

    it "refuse un fuseau inconnu" do
      sign_in("b.keller")
      post "/app/admin/sites", params: { site: { name: "X", time_zone: "Mars/Olympus" } }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "ne montre ni ne modifie un site propre à Globex (404 neutre)" do
      sign_in("b.keller")
      get "/app/admin/sites/#{globex_hq.public_id}"
      expect(response).to have_http_status(:not_found)
      patch "/app/admin/sites/#{globex_hq.public_id}", params: { site: { name: "Piraté" } }
      expect(response).to have_http_status(:not_found)
      expect(globex_hq.reload.name).to eq("Globex — siège")
    end

    it "réserve les champs du bâtiment partagé à l'entité principale, mais laisse Acme régler ses textes" do
      sign_in("b.keller")
      patch "/app/admin/sites/#{hall.public_id}", params: { site: { name: "Hall renommé" } }
      expect(response).to have_http_status(:forbidden)
      expect(hall.reload.name).to eq("Hall commun")

      patch "/app/admin/sites/#{hall.public_id}", params: { settings: { texts: { waiting_area: { fr: "Canapés du hall, côté Acme" } } } }
      expect(response).to have_http_status(:ok)
      expect(hall.site_tenant_for(acme).site_settings.text(:waiting_area, :fr)).to eq("Canapés du hall, côté Acme")
      expect(hall.site_tenant_for(globex).site_settings.text(:waiting_area, :fr)).to be_nil
    end

    it "supprime un site inutilisé, refuse un site partagé ou équipé d'un kiosque" do
      sign_in("b.keller")
      delete "/app/admin/sites/#{hall.public_id}"
      expect(response).to have_http_status(:forbidden)
      create(:kiosk, site: acme_hq)
      delete "/app/admin/sites/#{acme_hq.public_id}"
      expect(response).to have_http_status(:unprocessable_content)
      empty = create(:site, name: "Vide", tenants: [ acme ])
      delete "/app/admin/sites/#{empty.public_id}"
      expect(response).to have_http_status(:no_content), response.body
      expect(Site.exists?(empty.id)).to be(false)
      expect(audit_actions).to include("site.deleted")
    end
  end

  describe "ADM-03 : paramétrage du site" do
    it "règle fuseau, départ automatique, textes par langue, hôtes disponibles et site par défaut unique" do
      other = create(:site, name: "Acme — annexe", tenants: [ acme ])
      other.site_tenant_for(acme).update_settings!(default_site: true)
      sign_in("b.keller")
      patch "/app/admin/sites/#{acme_hq.public_id}",
            params: { site: { time_zone: "Europe/Berlin", auto_checkout_at: "19:30" },
                      settings: { default_site: true, hosts_mode: "list", host_logins: [ "D.Favre", "a.martin" ],
                                  texts: { instructions: { fr: "Badge visible", de: "Badge sichtbar" } } } }
      expect(response).to have_http_status(:ok)
      body = response.parsed_body["site"]
      expect(body).to include("time_zone" => "Europe/Berlin", "auto_checkout_at" => "19:30", "default_site" => true)
      expect(body["hosts"].map { |h| [ h["login"], h["name"] ] }).to eq([ [ "d.favre", "David Favre" ], [ "a.martin", "Anne Martin" ] ])
      expect(other.reload.site_tenant_for(acme).site_settings.default_site).to be(false)
      settings = acme_hq.reload.site_tenant_for(acme).site_settings
      expect(settings.host_allowed?("d.favre")).to be(true)
      expect(settings.host_allowed?("c.rossi")).to be(false)
      expect(audit_actions).to include("site.updated", "site_tenant.updated")
    end

    it "refuse une liste d'hôtes vide en mode liste, avec un message traduit" do
      sign_in("b.keller")
      patch "/app/admin/sites/#{acme_hq.public_id}", params: { settings: { hosts_mode: "list", host_logins: [] } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"]).to include("Liste des hôtes est obligatoire") # Plus de « (e) »
      patch "/app/admin/sites/#{acme_hq.public_id}?locale=de", params: { settings: { hosts_mode: "list", host_logins: [] } }
      expect(response.parsed_body["details"].join).to include("Gastgeberliste")
    end

    it "accepte un plan d'accès PDF (chiffré au repos) et refuse un faux PDF ou un fichier trop gros" do
      sign_in("b.keller")
      patch "/app/admin/sites/#{acme_hq.public_id}", params: { access_plan: pdf }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig("site", "plans", "access_plan", "content_type")).to eq("application/pdf")
      blob = acme_hq.reload.access_plan.blob
      expect(File.binread(ActiveStorage::Blob.service.path_for(blob.key))).not_to include("%PDF")
      get "/app/admin/sites/#{acme_hq.public_id}/plan", params: { kind: "access_plan" }
      expect(response.body).to start_with("%PDF-1.4")

      fake = Rack::Test::UploadedFile.new(StringIO.new("<html><script>alert(1)</script>"), "application/pdf", original_filename: "plan.pdf")
      patch "/app/admin/sites/#{acme_hq.public_id}", params: { parking_plan: fake }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["details"].join).to include("Type de fichier non accepté")

      big = Rack::Test::UploadedFile.new(StringIO.new("%PDF-#{'x' * 5.megabytes}"), "application/pdf", original_filename: "gros.pdf")
      patch "/app/admin/sites/#{acme_hq.public_id}", params: { parking_plan: big }
      expect(response).to have_http_status(:unprocessable_content)
      expect(acme_hq.reload.parking_plan).not_to be_attached
    end

    it "ne propose comme hôtes que les collaborateurs de l'entité (annuaire commun)" do
      sign_in("b.keller")
      get "/app/admin/hosts", params: { q: "mei" } # Gian Meier, collaborateur de Globex
      expect(response.parsed_body["hosts"]).to eq([])
      get "/app/admin/hosts", params: { q: "fav" }
      expect(response.parsed_body["hosts"]).to eq([ { "login" => "d.favre", "name" => "David Favre", "department" => "Ventes" } ])
      get "/app/admin/hosts", params: { q: "fa" }
      expect(response.parsed_body["hosts"]).to eq([])
      expect(response.body).not_to include("@")
    end

    it "sert au kiosque un état propre à chaque site d'une même entité" do
      annex = create(:site, name: "Acme — annexe", time_zone: "Europe/Berlin", tenants: [ acme ])
      states = [ acme_hq, annex ].map do |site|
        kiosk = create(:kiosk, site: site)
        post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
        get "/kiosk/state"
        response.parsed_body["site"]
      end
      expect(states.map { |s| [ s["name"], s["time_zone"] ] }).to eq([ [ "Acme — siège", "Europe/Zurich" ], [ "Acme — annexe", "Europe/Berlin" ] ])
    end
  end
end
