# frozen_string_literal: true

require "rails_helper"

# ADM-08 et plan du lot 1 §4.5 : jeton d'aperçu forgé, expiré, d'une autre entité, sur une route d'écriture
# ou hors du kiosque → refus neutre, zéro écriture, audit kiosk.preview_rejected (motif seul).
RSpec.describe "Aperçu du parcours au kiosque (ADM-08)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:acme_hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:globex_hq) { create(:site, name: "Globex — siège", tenants: [ globex ]) }
  let(:acme_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:globex_type) { with_tenant(globex) { create(:visitor_type, key: "globex_only") } }

  before { map_groups!(acme) }

  def issue(tenant: acme, site: acme_hq, visitor_type: acme_type) = KioskPreview.issue(tenant:, site:, visitor_type:).first

  def rejections = CrossTenant::AuditTrail.global_events.select { |e| e.action == "kiosk.preview_rejected" }.map { |e| e.after_data["reason"] }

  def json_headers(token) = { "Accept" => "application/json", KioskApp::BaseController::PREVIEW_HEADER => token }

  it "émet un jeton depuis le back-office (journalisé) et ouvre le kiosque de l'entité seule, sans tablette" do
    sign_in("b.keller")
    post "/app/admin/previews", params: { site: hall.public_id, visitor_type: acme_type.public_id }
    expect(response).to have_http_status(:created)
    url = response.parsed_body["url"]
    expect(with_tenant(acme) { AuditEvent.pluck(:action) }).to include("kiosk.previewed")

    get url
    expect(response).to have_http_status(:ok)
    context = JSON.parse(Nokogiri::HTML5(response.body).at_css("#kiosk")["data-context"])
    expect(context["tenants"].map { |t| t["name"] }).to eq([ "Acme SA" ]) # le hall sert aussi Globex : jamais en aperçu
    expect(context["kiosk"]).to be_nil
    expect(context.dig("preview", "visitor_type")).to eq(acme_type.public_id)

    get "/kiosk/state", headers: json_headers(url.split("/").last)
    expect(response.parsed_body["tenants"].size).to eq(1)
    get "/kiosk/theme", params: { tenant: globex.public_id }, headers: json_headers(url.split("/").last)
    expect(response).to have_http_status(:not_found)
  end

  it "refuse un site ou un type d'une autre entité à l'émission (404)" do
    sign_in("b.keller")
    post "/app/admin/previews", params: { site: globex_hq.public_id, visitor_type: acme_type.public_id }
    expect(response).to have_http_status(:not_found)
    post "/app/admin/previews", params: { site: acme_hq.public_id, visitor_type: globex_type.public_id }
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("a.martin")
    post "/app/admin/previews", params: { site: acme_hq.public_id, visitor_type: acme_type.public_id }
    expect(response.status).to be_in([ 403, 404 ])
  end

  it "refuse un jeton forgé, expiré ou incohérent, avec un motif journalisé et sans le jeton" do
    get "/kiosk/preview/#{issue}x"
    expect(response).to have_http_status(:not_found)
    get "/kiosk/preview/#{Seuil::SealedToken.generate(:kiosk_preview, { 't' => acme.public_id }, purpose: 'kiosk_preview')}"
    expect(response).to have_http_status(:not_found)
    expired = issue
    travel 11.minutes do
      get "/kiosk/preview/#{expired}"
      expect(response).to have_http_status(:gone)
    end
    get "/kiosk/preview/#{issue(tenant: acme, site: globex_hq)}"
    expect(response).to have_http_status(:not_found)
    get "/kiosk/preview/#{issue(visitor_type: globex_type)}"
    expect(response).to have_http_status(:not_found)
    expect(rejections).to eq(%w[invalid invalid expired mismatch mismatch])
    expect(CrossTenant::AuditTrail.global_events.map(&:after).join).not_to include(expired.first(20))
  end

  it "refuse le jeton sur une route qui écrit et hors du kiosque : zéro écriture" do
    kiosk = create(:kiosk, site: acme_hq)
    token = issue
    expect { post "/kiosk/heartbeat", headers: json_headers(token) }.not_to(change { kiosk.reload.last_seen_at })
    expect(response).to have_http_status(:not_found)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }, headers: json_headers(token)
    expect(response).to have_http_status(:not_found)
    expect(kiosk.reload.activated_at).to be_nil
    get "/app/admin/sites", headers: json_headers(token)
    expect(response).to redirect_to("/app/session/new") # le jeton n'ouvre pas le back-office
    expect(rejections).to eq(%w[route route])
  end

  it "n'enfile aucun job pendant un aperçu : jobs de l'application, e-mails et purges de fichiers (PC1)" do
    mailer = Class.new(ApplicationMailer) do
      def self.name = "PreviewProbeMailer"
      def probe = mail(to: "x@acme.example", subject: "x", body: "x")
    end
    stub_const("PreviewProbeMailer", mailer)
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "x.txt")
    Current.preview = KioskPreview.verify!(issue)
    expect do
      with_tenant(acme) { ApplicationJob.new.enqueue }
      mailer.probe.deliver_later
      blob.purge_later
    end.not_to(change(SolidQueue::Job, :count))
    Current.reset
    expect { mailer.probe.deliver_later }.to change(SolidQueue::Job, :count).by(1)
  ensure
    Current.reset
  end

  it "limite les essais de jeton d'aperçu (30 par minute et par adresse) et masque le Referer", :frozen_clock do
    get "/kiosk/preview/#{issue}"
    expect(response.headers["Referrer-Policy"]).to eq("no-referrer")
    30.times { get "/kiosk/preview/faux" }
    expect(response).to have_http_status(:too_many_requests)
  end

  it "simule une arrivée complète en aperçu : réponse rendue, zéro ligne écrite (relecture b07)" do
    token = issue(site: acme_hq)
    headers = json_headers(token).merge("Content-Type" => "application/json")
    body = { tenant: acme.public_id, visitor_type: acme_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
             answers: { first_name: "Marie", last_name: "Curie" } }
    counts = -> { with_tenant(acme) { [ Visitor, Visit, VisitVisitor, CheckIn, Signature, Notification ].map(&:count) } }
    expect { post "/kiosk/check_ins", params: body.to_json, headers: headers }.not_to(change(&counts))
    expect(response).to have_http_status(:created)
    expect(response.parsed_body["preview"]).to be(true)
    expect(User.where(login: "d.favre").count).to eq(0) # même la projection de l'hôte est annulée
  end

  it "sert les règlements à signer en aperçu, sans rien écrire (relecture b09)" do
    with_tenant(acme) { create(:policy, kind: "safety", active: true) }
    post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: acme_type.public_id, answers: { last_name: "Curie" } }.to_json,
                            headers: json_headers(issue).merge("Content-Type" => "application/json")
    expect(response.parsed_body["policies"].map { |p| p["kind"] }).to eq([ "safety" ])
  end
end
