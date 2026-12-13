# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, VIS-08, SECU-09, RGPD-04 (décision d'Axionyx du 28/11, lot C).
# « Copier » et « Ouvrir » sur la fiche de visite REDONNENT le lien en cours encore valable, celui de l'e-mail compris :
# un clic ne casse jamais le lien de l'invitation. Le jeton est gardé CHIFFRÉ seulement tant que le lien sert (effacé à
# la révocation, au dernier usage, à l'échéance, à la fin de la visite ; supprimé avec la personne). Chaque copie ou
# ouverture est journalisée sans le jeton. « Nouveau lien » est un geste à part qui annule l'ancien.
RSpec.describe "Lien du visiteur réutilisé depuis la fiche", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:favre) { User.find_or_create_by!(login: "d.favre") { |u| u.name = "David Favre" } }
  let(:visit) do
    with_tenant(acme) do
      create(:visit, site: site, visitor_type: VisitorType.install_defaults!.first, host_user: favre, scheduled_at: 2.days.from_now).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
  end
  let(:participation) { with_tenant(acme) { visit.visit_visitors.first } }

  def link!(mode: "copy", renew: false)
    post "/app/visits/#{visit.public_id}/visitor_link", params: { participation: participation.public_id, purpose: "cancel", mode: mode, renew: renew }, as: :json
  end

  # Lien de l'invitation, comme VisitorMailer l'émet.
  def emailed_token = with_tenant(acme) { VisitorLinks.issue!(visit, participation.visitor, "cancel", channel: "email", actor: "mailer").last }

  def events(action) = with_tenant(acme) { AuditEvent.where(action: action).order(:id).to_a }

  def link_path(token) = "/visit/#{token}"

  def raw_audit = AuditEvent.connection.select_all("SELECT * FROM audit_events").rows.flatten.join

  before { map_groups!(acme) }

  it "redonne le lien de l'e-mail au clic « Copier » : il reste valable, et la copie est journalisée sans le jeton" do
    token = emailed_token
    sign_in("d.favre")
    link!
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include("reused" => true, "renewed" => false)
    expect(URI(response.parsed_body["url"]).path).to eq(link_path(token))
    get link_path(token)
    expect(response).to have_http_status(:ok) # le lien de l'invitation n'est pas cassé
    expect(events("visit_link.issued").map { |e| e.after_data["channel"] }).to eq([ nil ]) # seul celui de l'e-mail
    expect(events("visit_link.shown").map(&:after_data)).to eq([ { "purpose" => "cancel", "mode" => "copy", "channel" => "back_office" } ])
    expect(raw_audit).not_to include(token)
  end

  it "journalise chaque ouverture et chaque copie, toujours avec le même lien" do
    token = emailed_token
    sign_in("a.martin")
    link!(mode: "open")
    link!
    expect(response.parsed_body["url"]).to include(token)
    expect(events("visit_link.shown").map { |e| [ e.actor_label, e.after_data["mode"] ] }).to eq([ %w[a.martin open], %w[a.martin copy] ])
  end

  it "crée un premier lien s'il n'y en a aucun, puis le redonne" do
    sign_in("d.favre")
    link!
    first = response.parsed_body
    expect(first).to include("reused" => false)
    link!
    expect(response.parsed_body).to include("reused" => true, "url" => first["url"])
    expect(events("visit_link.issued").size).to eq(1)
  end

  it "« Nouveau lien » annule l'ancien, celui de l'e-mail compris" do
    token = emailed_token
    sign_in("d.favre")
    link!(renew: true)
    expect(response.parsed_body).to include("renewed" => true)
    fresh = URI(response.parsed_body["url"]).path
    expect(fresh).not_to eq(link_path(token))
    get link_path(token)
    expect(response).to have_http_status(:gone)
    get fresh
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { VisitLink.where.not(revoked_at: nil).pluck(:url_token) }).to eq([ nil ]) # jeton révoqué oublié
  end

  it "refuse de redonner un lien en cours émis avant que les jetons soient gardés (409), sans le casser" do
    _, token = with_tenant(acme) { VisitLink.issue!(visit: visit, visitor: participation.visitor, purpose: "cancel") }
    sign_in("d.favre")
    link!
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body["details"].join).to include("Créez un nouveau lien")
    get link_path(token)
    expect(response).to have_http_status(:ok)
  end

  it "garde le jeton chiffré, et l'oublie au dernier usage, à l'échéance et à la fin de la visite" do
    token = emailed_token
    raw = VisitLink.connection.select_values("SELECT url_token FROM visit_links").join
    expect(raw).to be_present
    expect(raw).not_to include(token)

    post "/visit/#{token}/cancellation", as: :json # dernier usage du lien d'annulation
    expect(with_tenant(acme) { VisitLink.pluck(:url_token) }).to all(be_nil)

    with_tenant(acme) { visit.visit_visitors.update_all(status: "expected"); visit.reload.update!(status: "expected", cancelled_at: nil) } # rubocop:disable Rails/SkipsModelValidations
    emailed_token
    VisitLinkTokenSweepJob.perform_now(now: 1.hour.from_now)
    expect(with_tenant(acme) { VisitLink.where.not(url_token: nil).count }).to eq(1) # encore valable : gardé
    VisitLinkTokenSweepJob.perform_now(now: visit.ends_at + 1.minute) # visite finie
    expect(with_tenant(acme) { VisitLink.where.not(url_token: nil).count }).to eq(0)
  end

  it "supprime lien et jeton avec la personne (RGPD-04)" do
    emailed_token
    with_tenant(acme) { DataSubject.new(participation.visitor).erase! }
    expect(VisitLink.connection.select_value("SELECT COUNT(*) FROM visit_links WHERE url_token IS NOT NULL")).to eq(0)
  end
end
