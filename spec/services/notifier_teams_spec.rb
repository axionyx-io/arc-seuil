# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-06 (notification d'arrivée dans Microsoft Teams), INT-10 (intégration Teams), NOT-05
# (préférence de l'hôte respectée, assistant), NOT-04 (contenu minimal). Arrivée enregistrée → message Teams à qui l'a
# choisi, e-mail seulement à qui le garde ; texte rendu par la remise (job), jamais stocké.
RSpec.describe Notifier, ".teams", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  # Hôte membre de l'entité (un rôle) : seul un membre actuel reçoit l'avis (revue sécurité 1487bf9, LOW-2).
  let(:host) { with_tenant(acme) { create(:user, name: "David Favre", email: "d.favre@acme.example").tap { |u| create(:role_assignment, user: u) } } }
  let(:queued) { {} }

  before { allow(TeamsDeliveryJob).to receive(:perform_later) { |notification, params| queued[notification.id] = params } }

  def arrive!
    with_tenant(acme) do
      visit = create(:visit, site: site, host_user: host, purpose: "Audit confidentiel")
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", phone: "+41 21 555 55 55")
      check_in = create(:check_in, visit: visit, visitor: visitor, site: site)
      ArrivalRecorder.after_arrival!(check_in)
      check_in
    end
  end

  def rows(channel) = with_tenant(acme) { Notification.where(channel: channel).order(:id).to_a }
  def deliver_all = with_tenant(acme) { rows("teams").each { |n| TeamsDeliveryJob.perform_now(n, queued.fetch(n.id)) } }

  it "envoie l'avis d'arrivée dans Teams à l'hôte qui l'a choisi, et plus par e-mail s'il l'a retiré" do
    with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
    arrive!
    expect(rows("teams").map(&:recipient)).to eq([ "d.favre@acme.example" ])
    expect(rows("email")).to be_empty
    deliver_all
    message = Seuil::Adapters::Teams::Fake.deliveries.sole
    expect(message[:recipient]).to eq("d.favre@acme.example")
    expect(message[:text]).to include("Marie Curie", "Acme — siège", "Radium SA")
    expect(message[:text]).not_to include("Audit confidentiel", "555", "photo")
    expect(rows("teams").sole).to have_attributes(status: "sent", provider_ref: start_with("T-"))
  end

  it "n'envoie rien dans Teams à l'hôte qui ne l'a pas choisi ; suit la préférence de l'assistant" do
    assistant = with_tenant(acme) do
      a = create(:user, name: "Anne Martin", email: "a.martin@acme.example")
      create(:role_assignment, user: a) # membre de l'entité : seul un membre reçoit les avis délégués
      NotificationPreference.create!(user: a, email: true, teams: true)
      NotificationPreference.create!(user: host, email: true, teams: false, delegate_user: a, delegated_at: Time.current)
      a
    end
    arrive!
    expect(rows("teams").map(&:recipient)).to eq([ assistant.email ])
    expect(rows("email").map(&:recipient)).to contain_exactly("d.favre@acme.example", "a.martin@acme.example")
  end

  it "refuse un gabarit hors liste, reprend une panne de Teams et marque un refus « failed »" do
    expect { with_tenant(acme) { described_class.teams(template: "teams.libre", user: host, locale: "fr", visit: nil, params: {}) } }
      .to raise_error(ArgumentError)
    with_tenant(acme) { NotificationPreference.create!(user: host, email: true, teams: true) }
    arrive!
    notification = rows("teams").sole
    failing = Seuil::Adapters::Teams::Fake.new
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:teams, tenant: anything).and_return(failing)
    allow(failing).to receive(:post).and_raise(Seuil::Adapters::Teams::Base::Unavailable, "Teams HTTP 503")
    with_tenant(acme) { TeamsDeliveryJob.perform_now(notification, queued.fetch(notification.id)) }
    expect(notification.reload.status).to eq("queued") # reprise programmée
    allow(failing).to receive(:post).and_raise(Seuil::Adapters::Teams::Base::Error, "Teams HTTP 400")
    with_tenant(acme) { TeamsDeliveryJob.perform_now(notification, queued.fetch(notification.id)) }
    expect(notification.reload).to have_attributes(status: "failed", error: "Teams HTTP 400")
    # R3 (résilience) : l'avis n'est jamais perdu, l'hôte l'a déjà par e-mail (préférence gardée) : pas de doublon.
    expect(rows("email").map(&:recipient)).to eq([ "d.favre@acme.example" ])
  end

  # Résilience R3/R6 (panne Microsoft 365 des 12-13/11) : Teams muet → l'arrivée et la liste d'urgence passent, l'avis
  # part par e-mail à l'hôte qui avait choisi Teams seul, journalisé.
  it "replie l'avis sur l'e-mail quand le flux Teams ne répond pas, sans gêner l'arrivée ni la liste d'urgence" do
    url = "https://prod-01.westeurope.logic.azure.com/workflows/x/triggers/manual/paths/invoke?sig=S"
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:teams, tenant: anything)
                                            .and_return(Seuil::Adapters::Teams::Workflow.new(config: { workflow_url: url, timeout: 2 }))
    stub_request(:post, url).to_timeout
    with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
    check_in = arrive!
    expect(rows("email")).to be_empty
    notification = rows("teams").sole
    job = TeamsDeliveryJob.new(notification, queued.fetch(notification.id))
    job.exception_executions = { "[Seuil::Adapters::Teams::Base::Unavailable]" => 2 } # dernier des 3 essais
    with_tenant(acme) { job.perform_now }
    # Avis d'arrivée de repli à l'hôte, une fois ; aucune trace « sans destinataire » : l'hôte était prévenu par Teams.
    expect(rows("email").map(&:recipient)).to eq([ "d.favre@acme.example" ])
    roster = CrossTenant::Emergency.roster(site, AuthContext.new(host, acme), journal: false)
    expect(roster.map(&:check_in_id)).to include(check_in.public_id) # la liste d'urgence ne dépend pas de Teams
  end

  it "rend le texte dans les trois langues, sans motif, téléphone ni coordonnées" do
    check_in = arrive!
    %w[fr de en].each do |locale|
      text = with_tenant(acme) { TeamsText.render("teams.visitor_arrived", { check_in: check_in }, locale: locale) }
      expect(text).to include("Marie Curie")
      expect(text).not_to include("Audit confidentiel", "555", "translation missing")
    end
  end

  # Revue de 1487bf9 (MEDIUM) et G5 Axionyx du 14/11 09h13 : en production, Teams simulé ou non relié ne rend jamais
  # « envoyé » ; l'hôte « Teams seul » reçoit l'avis par e-mail, quel que soit le chemin.
  describe "jamais d'envoi simulé en production" do
    def deliver_emails
      with_tenant(acme) do
        rows("email").select { |n| n.status == "queued" }.each do |n|
          NotificationDeliveryJob.perform_now(n, "HostMailer", "visitor_arrived", { check_in: CheckIn.last })
        end
      end
    end

    it "envoie par e-mail à l'hôte « Teams seul » quand Teams est simulé en production, rien dans Teams" do
      with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
      allow(Rails.env).to receive(:production?).and_return(true)
      arrive!
      expect(rows("teams")).to be_empty
      expect(rows("email").map(&:recipient)).to eq([ "d.favre@acme.example" ])
      deliver_emails
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to include("d.favre@acme.example")
      expect(Seuil::Adapters::Teams::Fake.deliveries).to be_empty
    end

    it "fait échouer le message en file quand la variable est retirée ensuite, et replie l'avis sur l'e-mail" do
      with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
      arrive!
      notification = rows("teams").sole
      allow(Rails.env).to receive(:production?).and_return(true)
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :teams).and_return("none") # défaut de production sans réglage
      with_tenant(acme) { TeamsDeliveryJob.perform_now(notification, queued.fetch(notification.id)) }
      expect(notification.reload).to have_attributes(status: "failed", error: "teams_unlinked")
      expect(rows("email").map(&:recipient)).to eq([ "d.favre@acme.example" ])
      deliver_emails
      expect(ActionMailer::Base.deliveries.flat_map(&:to)).to include("d.favre@acme.example")
      expect(Seuil::Adapters::Teams::Fake.deliveries).to be_empty
    end
  end

  # Revue sécurité 1487bf9 (LOW-2) : l'hôte est recontrôlé « membre actuel » au choix des destinataires ET à la remise.
  describe "destinataire recontrôlé" do
    it "n'adresse rien dans Teams à un hôte qui n'est plus membre de l'entité" do
      with_tenant(acme) do
        NotificationPreference.create!(user: host, email: true, teams: true)
        RoleAssignment.where(user: host).delete_all
      end
      arrive!
      expect(rows("teams")).to be_empty
    end

    it "ne remet pas le message en file à un destinataire retiré de l'entité entre-temps, sans repli e-mail" do
      with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
      arrive!
      notification = rows("teams").sole
      with_tenant(acme) { RoleAssignment.where(user: host).delete_all }
      with_tenant(acme) { TeamsDeliveryJob.perform_now(notification, queued.fetch(notification.id)) }
      expect(notification.reload).to have_attributes(status: "failed", error: "recipient_not_member")
      expect(Seuil::Adapters::Teams::Fake.deliveries).to be_empty
      expect(rows("email")).to be_empty
    end
  end

  # Revue review_int10_audit (lignes 137 et 138) : appartenance contrôlée AVANT le repli e-mail de Teams non relié ; un
  # avis Teams de plus de 2 h ne part plus, ni dans Teams ni par e-mail.
  describe "repli et fraîcheur" do
    it "ne replie pas sur l'e-mail un avis Teams non relié pour un hôte parti de l'entité" do
      with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
      arrive!
      notification = rows("teams").sole
      with_tenant(acme) { RoleAssignment.where(user: host).delete_all }
      allow(Seuil.config).to receive(:dig).and_call_original
      allow(Seuil.config).to receive(:dig).with(:adapters, :teams).and_return("none")
      with_tenant(acme) { TeamsDeliveryJob.perform_now(notification, queued.fetch(notification.id)) }
      expect(notification.reload).to have_attributes(status: "failed", error: "recipient_not_member")
      expect(rows("email")).to be_empty
    end

    it "tient pour périmé un avis Teams de plus de 2 h : rien dans Teams, aucun repli e-mail" do
      with_tenant(acme) { NotificationPreference.create!(user: host, email: false, teams: true) }
      arrive!
      notification = rows("teams").sole
      notification.update_columns(created_at: 3.hours.ago) # rubocop:disable Rails/SkipsModelValidations
      with_tenant(acme) { TeamsDeliveryJob.perform_now(notification, queued.fetch(notification.id)) }
      expect(notification.reload).to have_attributes(status: "failed", error: "périmé")
      expect([ Seuil::Adapters::Teams::Fake.deliveries, rows("email") ]).to eq([ [], [] ])
    end
  end
end
