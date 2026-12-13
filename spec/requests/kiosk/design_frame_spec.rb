# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 E1 (tablette simulée dans l'entité), V2-18 ; dérogation CSP acceptée par Axionyx le 02/12
# 17h07 : /kiosk/design/:token est la SEULE page encadrable (frame-ancestors 'self'), toute autre réponse garde 'none'.
RSpec.describe "Tablette simulée du Studio : /kiosk/design (V2-17/18)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:other_site) { create(:site, tenants: [ globex ]) }

  before { map_groups!(acme) }

  def frame_ancestors
    response.headers["Content-Security-Policy"].to_s[/frame-ancestors [^;]*/]
  end

  def design_token(tenant: acme, at_site: site) = KioskPreview.issue_design(tenant: tenant, site: at_site).first

  describe "jeton" do
    it "ouvre le vrai kiosque de l'entité, en mode design, encadrable par la même origine seulement" do
      get "/kiosk/design/#{design_token}"
      expect(response).to have_http_status(:ok)
      expect(frame_ancestors).to eq("frame-ancestors 'self'")
      expect(response.headers).to include("Cache-Control" => "no-store", "Referrer-Policy" => "no-referrer")
      context = JSON.parse(Nokogiri::HTML(response.body).at_css("[data-context]")["data-context"])
      expect(context["preview"]).to include("design" => true, "visitor_type" => nil)
      expect(context["tenants"].map { |t| t["public_id"] }).to eq([ acme.public_id ])
    end

    it "sert l'état en mode design par l'en-tête d'aperçu, sans rien écrire" do
      token = design_token
      expect {
        get "/kiosk/state", headers: { "X-Seuil-Preview" => token }
      }.not_to change(Kiosk, :count)
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["preview"]).to include("design" => true)
    end

    it "refuse un jeton d'aperçu ordinaire (autre clé), altéré ou échu, sans être encadrable", :frozen_clock do
      type = with_tenant(acme) { VisitorType.install_defaults!.first }
      preview_token, = KioskPreview.issue(tenant: acme, site: site, visitor_type: type)
      get "/kiosk/design/#{preview_token}"
      expect(response).to have_http_status(:not_found)
      expect(frame_ancestors).to eq("frame-ancestors 'none'")
      get "/kiosk/preview/#{design_token}" # et l'inverse (contrôle de code m9) : la page d'aperçu refuse un jeton design
      expect(response).to have_http_status(:not_found)
      get "/kiosk/design/#{design_token}x"
      expect(response).to have_http_status(:not_found)
      token = design_token
      travel KioskPreview::TTL + 1.second
      get "/kiosk/design/#{token}"
      expect(response).to have_http_status(:gone)
    end

    it "refuse un site qui n'est pas servi par l'entité du jeton" do
      get "/kiosk/design/#{design_token(tenant: acme, at_site: other_site)}"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "émission (back-office)" do
    it "donne un jeton pour un site de l'entité, journalisé ; 404 pour un site d'une autre entité" do
      sign_in("b.keller")
      post "/app/admin/kiosk_design_sessions", params: { site: site.public_id }
      expect(response).to have_http_status(:created)
      expect(response.parsed_body["url"]).to start_with("/kiosk/design/")
      expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.design_opened").count }).to eq(1)
      post "/app/admin/kiosk_design_sessions", params: { site: other_site.public_id }
      expect(response).to have_http_status(:not_found)
    end
  end

  # Aucune autre page de Seuil n'est encadrable : chaque route GET de l'application, appelée sans session (réponse de
  # refus ou page), garde frame-ancestors 'none' dès qu'elle porte une CSP ; seule /kiosk/design/:token dit 'self'.
  it "aucune autre route n'est encadrable (frame-ancestors 'none' partout ailleurs)" do
    routes = Rails.application.routes.routes.filter_map do |route|
      verb = route.verb.to_s
      path = route.path.spec.to_s.sub("(.:format)", "")
      next unless verb.include?("GET") && path.start_with?("/") && !path.start_with?("/rails", "/cable", "/kiosk/design")

      path.gsub(/\(.*?\)/, "").gsub(/:\w+/, "x").gsub("*path", "x")
    end.uniq
    expect(routes.size).to be > 80
    framable = routes.filter_map do |path|
      get path
      fa = frame_ancestors
      "#{path} → #{fa}" if fa && fa != "frame-ancestors 'none'"
    rescue ActionController::RoutingError, ActiveRecord::RecordNotFound, ActionView::MissingTemplate
      nil # route sans page dans cette application (gabarits PWA de Rails non utilisés) : aucune réponse à encadrer
    end
    expect(framable).to eq([])
  end
end
