# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-11, VIS-15 (propositions Outlook visibles de leur seul organisateur ; confirmation par les
# écrans de visite : création, modification, annulation ; « écarter » journalisé), VIS-16 (une visite née d'une
# proposition Outlook suit l'approbation comme toute autre ; revue de code du 14/11 15h08).
RSpec.describe "Invitations Outlook à confirmer (INT-11, VIS-15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }

  before do
    map_groups!(acme)
    %w[d.favre a.martin].each { |login| sign_in(login) && delete("/app/session") }
  end

  def user(login) = User.find_by!(login: login)
  def invitation_for(login, **attrs) = with_tenant(acme) { create(:inbound_invitation, host_user: user(login), **attrs) }

  it "ne montre à l'hôte que SES propositions en attente, et refuse celles d'un collègue" do
    mine = invitation_for("d.favre")
    other = invitation_for("a.martin")
    sign_in("d.favre")
    get "/app/invitations", as: :json
    expect(response.parsed_body["invitations"].map { |i| i["id"] }).to eq([ mine.public_id ])
    expect(response.parsed_body.dig("invitations", 0, "visitors")).to eq([ { "name" => "Marie Curie", "email" => "marie@radium.example" } ])
    get "/app/invitations/#{other.public_id}", as: :json
    expect(response).to have_http_status(:not_found)
    post "/app/invitations/#{other.public_id}/dismiss", as: :json
    expect(response).to have_http_status(:not_found)
    post "/app/invitations/#{mine.public_id}/dismiss", as: :json
    expect(response).to have_http_status(:no_content)
    expect(with_tenant(acme) { [ mine.reload.status, AuditEvent.where(action: "invitation.dismissed").count ] }).to eq([ "dismissed", 1 ])
  end

  it "confirme la proposition en créant la visite, et ignore la proposition d'un autre hôte passée en paramètre" do
    mine = invitation_for("d.favre", sender_authenticated: true)
    other = invitation_for("a.martin")
    sign_in("d.favre")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00") },
                                  visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } ], invitation: mine.public_id }, as: :json
    expect(response).to have_http_status(:created)
    visit = with_tenant(acme) { Visit.find_by!(public_id: response.parsed_body.dig("visit", "public_id")) }
    expect(with_tenant(acme) { mine.reload && [ mine.status, mine.visit ] }).to eq([ "confirmed", visit ])
    expect(with_tenant(acme) { Notification.where(template: "visitor_mailer.invitation").count }).to eq(1)
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 11:00") },
                                  visitors: [ { last_name: "Langevin" } ], invitation: other.public_id }, as: :json
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { other.reload.status }).to eq("pending")
  end

  it "applique une modification puis une annulation de la réunion à la visite confirmée" do
    visit = with_tenant(acme) { create(:visit, site: site, host_user: user("d.favre"), scheduled_at: 3.days.from_now.change(hour: 9)) }
    update = invitation_for("d.favre", visit: visit, starts_at: 4.days.from_now.change(hour: 13))
    sign_in("d.favre")
    local = update.starts_at.in_time_zone("Europe/Zurich").strftime("%Y-%m-%d %H:%M")
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: local }, invitation: update.public_id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { [ visit.reload.scheduled_at, update.reload.status ] }).to eq([ update.starts_at, "applied" ])
    cancel = invitation_for("d.favre", visit: visit, kind: "cancel")
    delete "/app/visits/#{visit.public_id}", params: { invitation: cancel.public_id }, as: :json
    expect(with_tenant(acme) { [ visit.reload.status, cancel.reload.status ] }).to eq(%w[cancelled applied])
  end

  # Revue sécurité 5d3c081 (LOW rendu bloquant) : proposition NON authentifiée → chaque invité proposé doit être ajouté
  # explicitement par l'hôte (confirmed_guests), sinon refus ; une adresse hors proposition n'est pas concernée.
  it "refuse de créer la visite d'une proposition non authentifiée tant que l'hôte n'a pas confirmé chaque invité" do
    mine = invitation_for("d.favre", sender_authenticated: false)
    sign_in("d.favre")
    book = lambda do |confirmed|
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00") },
                                    visitors: [ { first_name: "Marie", last_name: "Curie", email: "Marie@Radium.example" },
                                                { last_name: "Langevin", email: "paul@langevin.example" } ],
                                    invitation: mine.public_id, confirmed_guests: confirmed }.compact, as: :json
    end
    book.call(nil)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body.dig("fields", "visitors")).to eq(I18n.t("app.visits.confirm_guests", locale: :fr))
    expect(with_tenant(acme) { [ Visit.count, mine.reload.status ] }).to eq([ 0, "pending" ])
    book.call([ "marie@radium.example" ])
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { mine.reload.status }).to eq("confirmed")
  end

  # Revue de code du 14/11 15h08 : l'invitation Outlook ne contourne jamais l'approbation (VIS-16).
  describe "type de visiteur à approuver" do
    let(:approval_type) { with_tenant(acme) { create(:visitor_type, requires_approval: true) } }

    def book_from(invitation, visitor_type)
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00") },
                                    visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } ], invitation: invitation.public_id }, as: :json
    end

    def emails(template) = with_tenant(acme) { Notification.where(template: template).pluck(:recipient) }

    def without_approvers!
      with_tenant(acme) { user("d.favre").update!(manager_id: nil) }
      admin = Role.built_in.find_by!(key: "admin")
      admin.update_column(:permissions, admin.permissions - [ Seuil::Permissions::VISITS_APPROVE ]) # rubocop:disable Rails/SkipsModelValidations
    end

    before { sign_in("b.keller") && delete("/app/session") } # responsable de d.favre dans l'annuaire de test

    it "crée la visite EN ATTENTE d'approbation : aucune invitation au visiteur, l'approbateur est prévenu" do
      mine = invitation_for("d.favre", sender_authenticated: true)
      sign_in("d.favre")
      book_from(mine, approval_type)
      expect(response).to have_http_status(:created)
      expect(response.parsed_body["approval_pending"]).to be(true)
      visit = with_tenant(acme) { Visit.find_by!(public_id: response.parsed_body.dig("visit", "public_id")) }
      expect(visit.status).to eq("pending_approval")
      expect(with_tenant(acme) { mine.reload && [ mine.status, mine.visit ] }).to eq([ "confirmed", visit ])
      expect(emails("visitor_mailer.invitation")).to be_empty
      expect(emails("host_mailer.approval_requested")).to eq([ user("b.keller").email ])
    end

    it "contre-épreuve : un type sans approbation donne une visite attendue et l'invitation part" do
      mine = invitation_for("d.favre", sender_authenticated: true)
      sign_in("d.favre")
      book_from(mine, visitor_type)
      expect(response).to have_http_status(:created)
      expect(response.parsed_body["approval_pending"]).to be(false)
      expect(with_tenant(acme) { Visit.find_by!(public_id: response.parsed_body.dig("visit", "public_id")).status }).to eq("expected")
      expect(emails("visitor_mailer.invitation")).to eq([ "marie@radium.example" ])
      expect(emails("host_mailer.approval_requested")).to be_empty
    end

    it "refuse la création sans approbateur possible (422 no_approver) : la proposition reste à confirmer" do
      mine = invitation_for("d.favre", sender_authenticated: true)
      sign_in("d.favre")
      without_approvers!
      book_from(mine, approval_type)
      expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "no_approver" ])
      expect(with_tenant(acme) { [ Visit.count, mine.reload.status, mine.visit_id ] }).to eq([ 0, "pending", nil ])
      expect(emails("visitor_mailer.invitation")).to be_empty
    end

    it "modification Outlook d'une visite approuvée : de nouveau en attente ; sans approbateur, refusée et la proposition reste" do
      visit = with_tenant(acme) do
        create(:visit, site: site, visitor_type: approval_type, host_user: user("d.favre"), scheduled_at: 3.days.from_now.change(hour: 9),
                       status: "expected", approved_by: user("b.keller"), approval_decided_at: Time.current)
      end
      update = invitation_for("d.favre", visit: visit, starts_at: 4.days.from_now.change(hour: 13))
      local = update.starts_at.in_time_zone("Europe/Zurich").strftime("%Y-%m-%d %H:%M")
      sign_in("d.favre")
      without_approvers!
      patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: local }, invitation: update.public_id }, as: :json
      expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "no_approver" ])
      expect(with_tenant(acme) { [ visit.reload.status, update.reload.status ] }).to eq(%w[expected pending]) # réglée DANS la transaction annulée
      with_tenant(acme) { user("d.favre").update!(manager_id: user("b.keller").id) }
      patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: local }, invitation: update.public_id }, as: :json
      expect(response).to have_http_status(:ok)
      expect(with_tenant(acme) { [ visit.reload.status, visit.scheduled_at, update.reload.status ] }).to eq([ "pending_approval", update.starts_at, "applied" ])
    end
  end

  # Audit de recette du 17/11 : une proposition sans visite n'avait aucun fuseau, l'écran prenait celui
  # du navigateur. Le serveur donne celui du site où la visite sera créée par défaut (site par défaut de l'entité).
  it "donne le fuseau du site par défaut pour une proposition, celui du site de la visite sinon" do
    with_tenant(acme) { create(:site, name: "Acme — Austin", time_zone: "America/Chicago", tenants: [ acme ]) }
    site.site_tenant_for(acme).update_settings!(default_site: true)
    invitation_for("d.favre")
    sign_in("d.favre")
    get "/app/invitations", as: :json
    expect(response.parsed_body.dig("invitations", 0, "time_zone")).to eq("Europe/Zurich")
  end
end
