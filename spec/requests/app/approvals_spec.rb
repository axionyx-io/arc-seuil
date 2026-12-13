# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16 (approbation d'une visite par un responsable avant l'envoi de l'invitation) : aucune
# invitation avant l'approbation ; approbateur = responsable de l'hôte dans l'annuaire (membre de l'entité) ou
# visits.approve ; jamais l'hôte lui-même ; approbation → invitations ; refus → visite annulée, hôte prévenu ; journalisé.
RSpec.describe "Approbation des visites (VIS-16)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(requires_approval: true) } } }

  before do
    map_groups!(acme)
    %w[b.keller d.favre a.martin].each { |login| sign_in(login) && delete("/app/session") } # comptes projetés (b.keller = responsable de d.favre)
  end

  def user(login) = User.find_by!(login: login)
  def emails(template) = with_tenant(acme) { Notification.where(template: template).pluck(:recipient) }

  def book!(as:, visitor_type: type, recurrence: nil, host: nil)
    sign_in(as)
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00"),
                                           host: host }.compact,
                                  visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } ],
                                  recurrence: recurrence }.compact, as: :json
    delete "/app/session"
    with_tenant(acme) { Visit.where(recurrence_parent_id: nil).order(:id).last }
  end

  # Relecture d'Axionyx du 28/11 sur la démo : un approbateur SANS adresse (compte de secours local, administrateur) donnait
  # une ligne « Échec — destinataire sans adresse » dans Envois. Il n'est pas prévenu par e-mail (il voit la visite dans
  # Approbations) ; aucun envoi voué à l'échec n'est créé.
  it "ne crée aucun e-mail d'approbation vers un approbateur sans adresse" do
    user("b.keller").update_columns(email: nil) # rubocop:disable Rails/SkipsModelValidations
    visit = book!(as: "d.favre")
    expect(visit.status).to eq("pending_approval")
    expect(with_tenant(acme) { Notification.where(template: "host_mailer.approval_requested", status: "failed").count }).to eq(0)
    expect(emails("host_mailer.approval_requested")).to all(be_present)
    sign_in("b.keller")
    get "/app/approvals", as: :json
    expect(response.parsed_body["approvals"].map { |a| a["public_id"] }).to eq([ visit.public_id ])
  end

  it "met la visite en attente sans invitation, prévient le responsable de l'hôte, puis invite à l'approbation" do
    visit = book!(as: "d.favre")
    expect(visit.status).to eq("pending_approval")
    expect(emails("visitor_mailer.invitation")).to be_empty
    expect(emails("host_mailer.approval_requested")).to include(user("b.keller").email)
    sign_in("b.keller")
    get "/app/approvals", as: :json
    expect(response.parsed_body["approvals"].map { |a| a["public_id"] }).to eq([ visit.public_id ])
    post "/app/approvals/#{visit.public_id}/approve", as: :json
    expect(response.parsed_body).to include("invitations" => 1)
    expect(with_tenant(acme) { visit.reload }).to have_attributes(status: "expected", approved_by: user("b.keller"))
    expect(emails("visitor_mailer.invitation")).to eq([ "marie@radium.example" ])
    expect(with_tenant(acme) { AuditEvent.where(action: %w[visit.approval_requested visit.approved]).count }).to eq(2)
  end

  # Audit neutre du 26/11 : « le demandeur n'est pas prévenu de l'approbation ».
  it "prévient le demandeur de l'approbation, par e-mail" do
    visit = book!(as: "d.favre")
    sign_in("b.keller")
    post "/app/approvals/#{visit.public_id}/approve", as: :json
    expect(emails("host_mailer.visit_approved")).to eq([ user("d.favre").email ])
  end

  it "ne laisse jamais l'hôte approuver sa propre visite, ni un collègue qui n'est pas approbateur" do
    visit = book!(as: "d.favre")
    %w[d.favre a.martin].each do |login|
      sign_in(login)
      get "/app/approvals", as: :json
      expect(response.parsed_body["approvals"]).to eq([]), login
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      expect(response).to have_http_status(:not_found), login
      delete "/app/session"
    end
    expect(with_tenant(acme) { visit.reload.status }).to eq("pending_approval")
  end

  it "refuse : la visite est annulée, l'hôte prévenu, aucun visiteur ne reçoit rien" do
    visit = book!(as: "d.favre")
    sign_in("b.keller")
    post "/app/approvals/#{visit.public_id}/refuse", as: :json
    expect(with_tenant(acme) { visit.reload.status }).to eq("cancelled")
    expect(emails("host_mailer.visit_refused")).to eq([ user("d.favre").email ])
    expect(emails("visitor_mailer.invitation") + emails("visitor_mailer.cancelled")).to be_empty
    post "/app/approvals/#{visit.public_id}/approve", as: :json
    expect(response).to have_http_status(:conflict) # décidée : 409 nommé pour l'approbateur (revue 30e52b7)
    expect(response.parsed_body).to eq("error" => "already_decided")
  end

  it "n'attend pas pour un type sans approbation ; quatre yeux : l'auteur n'approuve jamais sa demande ; jamais au kiosque en attente" do
    other = with_tenant(acme) { create(:visitor_type, requires_approval: false) }
    expect(book!(as: "d.favre", visitor_type: other).status).to eq("expected")
    # G5 Axionyx du 14/11 11h29 : l'administrateur qui pré-annonce pour un autre hôte n'approuve pas sa propre demande ; ici
    # il est aussi le responsable de l'hôte et le seul à détenir la permission : aucun approbateur possible → refus nommé.
    count = with_tenant(acme) { Visit.count }
    sign_in("b.keller")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00"),
                                           host: "d.favre" }, visitors: [ { last_name: "Curie" } ] }, as: :json
    expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "no_approver" ])
    delete "/app/session"
    expect(with_tenant(acme) { Visit.count }).to eq(count)
    # Sa propre visite : ni lui (hôte et auteur) ni personne d'autre ne peut l'approuver ici → refus nommé, jamais muet.
    count = with_tenant(acme) { Visit.count }
    sign_in("b.keller")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00") },
                                  visitors: [ { last_name: "Curie" } ] }, as: :json
    expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "no_approver" ])
    delete "/app/session"
    expect(with_tenant(acme) { Visit.count }).to eq(count)
    pending = book!(as: "d.favre")
    expect(with_tenant(acme) { Visit.expected.where(id: pending.id) }).to be_empty # le kiosque ne lit que « expected »
  end

  it "approuve toute la série d'un coup" do
    root = book!(as: "d.favre", recurrence: { freq: "weekly", interval: 1, until: 20.days.from_now.to_date.iso8601 })
    series = with_tenant(acme) { Visit.where(id: root.id).or(Visit.where(recurrence_parent_id: root.id)) }
    expect(with_tenant(acme) { series.pluck(:status).uniq }).to eq([ "pending_approval" ])
    sign_in("b.keller")
    post "/app/approvals/#{root.public_id}/approve", as: :json
    expect(with_tenant(acme) { series.pluck(:status).uniq }).to eq([ "expected" ])
    expect(emails("visitor_mailer.invitation").size).to eq(1) # une invitation de série (.ics récurrent)
  end

  # Revue 30e52b7 (MEDIUM) et secu 30e52b7, tranchés par Axionyx (14/11 11h23 et 11h29).
  describe "une seule décision, quatre yeux, nouvelle approbation après modification" do
    it "un double clic n'envoie les invitations qu'une fois : la seconde approbation reçoit 409 nommé" do
      visit = book!(as: "d.favre")
      sign_in("b.keller")
      2.times { post "/app/approvals/#{visit.public_id}/approve", as: :json }
      expect([ response.status, response.parsed_body ]).to eq([ 409, { "error" => "already_decided" } ])
      expect(emails("visitor_mailer.invitation")).to eq([ "marie@radium.example" ])
      expect(with_tenant(acme) { AuditEvent.where(action: "visit.approved").count }).to eq(1)
    end

    it "approuver puis refuser : le refus reçoit 409, aucun e-mail de refus pour une visite approuvée" do
      visit = book!(as: "d.favre")
      sign_in("b.keller")
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      post "/app/approvals/#{visit.public_id}/refuse", as: :json
      expect(response).to have_http_status(:conflict)
      expect(with_tenant(acme) { visit.reload.status }).to eq("expected")
      expect(emails("host_mailer.visit_refused")).to be_empty
      expect(with_tenant(acme) { AuditEvent.where(action: "visit.refused").count }).to eq(0)
    end

    it "l'auteur de la demande n'en est jamais l'approbateur, même devenu responsable de l'hôte choisi" do
      with_tenant(acme) { user("d.favre").update!(manager_id: user("a.martin").id) } # l'accueil, responsable de l'hôte
      visit = book!(as: "a.martin", host: "d.favre")
      expect(visit.status).to eq("pending_approval")
      sign_in("a.martin")
      get "/app/approvals", as: :json
      expect(response.parsed_body["approvals"]).to eq([])
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      expect(response).to have_http_status(:not_found)
      delete "/app/session"
      sign_in("b.keller") # visits.approve : un autre que l'auteur décide
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      expect(with_tenant(acme) { visit.reload.status }).to eq("expected")
    end

    # VIS-08 : le visiteur DÉJÀ invité est prévenu tout de suite (« à confirmer », sans QR), et la
    # ré-approbation lui envoie « Visite modifiée », pas une invitation neuve (spec/requests/app/visit_change_reapproval_spec.rb).
    it "une visite approuvée dont la date change repasse en attente, avis « à confirmer » au visiteur, « modifiée » à la nouvelle décision" do
      visit = book!(as: "d.favre")
      sign_in("b.keller")
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      delete "/app/session"
      sign_in("d.favre")
      patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: 4.days.from_now.strftime("%Y-%m-%d 14:00") } }, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["notified"]).to be(true)
      expect(with_tenant(acme) { visit.reload }).to have_attributes(status: "pending_approval", approved_by: nil)
      expect(emails("visitor_mailer.updated")).to be_empty
      expect(emails("visitor_mailer.pending_change")).to eq([ "marie@radium.example" ])
      expect(emails("host_mailer.approval_requested").count(user("b.keller").email)).to eq(2) # prévenu de nouveau
      delete "/app/session"
      sign_in("b.keller")
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      expect(emails("visitor_mailer.invitation").size).to eq(1) # pas d'invitation neuve…
      expect(emails("visitor_mailer.updated")).to eq([ "marie@radium.example" ]) # …mais « Visite modifiée », à la nouvelle date
    end
  end

  # Revue cdc_baf3297 (MEDIUM, Axionyx 13h03) : zéro approbateur n'est JAMAIS muet. Installation Cloud sans annuaire ni
  # responsable, où aucun rôle ne porte « Approuver les visites » : création et modification refusées (422 nommé),
  # journalisées, rien n'est écrit.
  describe "aucun approbateur possible" do
    def without_approvers!
      with_tenant(acme) { user("d.favre").update!(manager_id: nil) }
      admin = Role.built_in.find_by!(key: "admin")
      admin.update_column(:permissions, admin.permissions - [ Seuil::Permissions::VISITS_APPROVE ]) # rubocop:disable Rails/SkipsModelValidations
    end

    it "refuse la création d'une visite à approuver (422 nommé, audit), sans rien enregistrer" do
      sign_in("d.favre") # la connexion reprojette l'annuaire de test : réglage APRÈS elle
      without_approvers!
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00") },
                                    visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } ] }, as: :json
      expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "no_approver" ])
      expect(response.parsed_body["details"]).to eq([ I18n.t("app.visits.no_approver", locale: :fr) ])
      expect(with_tenant(acme) { [ Visit.count, AuditEvent.where(action: "visit.no_approver").count ] }).to eq([ 0, 1 ])
      expect(emails("visitor_mailer.invitation") + emails("host_mailer.approval_requested")).to be_empty
    end

    it "refuse la modification qui remettrait en attente une visite sans approbateur, sans rien changer" do
      visit = book!(as: "d.favre")
      sign_in("b.keller")
      post "/app/approvals/#{visit.public_id}/approve", as: :json
      delete "/app/session"
      sign_in("d.favre")
      without_approvers!
      scheduled = with_tenant(acme) { visit.reload.scheduled_at }
      patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: 5.days.from_now.strftime("%Y-%m-%d 14:00") } }, as: :json
      expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "no_approver" ])
      expect(with_tenant(acme) { visit.reload }).to have_attributes(status: "expected", scheduled_at: scheduled) # rien n'a changé
      expect(with_tenant(acme) { AuditEvent.where(action: "visit.no_approver").count }).to eq(1) # journalisé malgré l'annulation
    end
  end
end
