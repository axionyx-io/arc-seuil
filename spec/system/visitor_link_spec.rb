# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, VIS-08, VIS-11, NOT-07, SECU-09 (ordre d'Axionyx du 28/11, lot C).
# De l'écran à l'effet : sur la fiche de visite, l'hôte copie le lien d'annulation de son visiteur (celui de l'e-mail,
# qui reste valable), l'ouvre (la page du visiteur annule vraiment sa venue), ou en crée un nouveau après confirmation.
# Panneau accessible (axe-core).
RSpec.describe "Fiche de visite : lien du visiteur", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def open_visit
    sign_in_through_ui("d.favre")
    expect(page).to have_css("[data-testid='signed-in']")
    record = with_tenant(acme) do
      create(:visit, site: site, visitor_type: VisitorType.install_defaults!.first, host_user: User.find_by!(login: "d.favre"),
                     scheduled_at: 3.days.from_now.utc.change(hour: 9)).tap do |v|
        create(:visit_visitor, visit: v, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
      end
    end
    visit "/app#/visits/#{record.public_id}"
    record
  end

  # Décision d'Axionyx du 28/11 : « Copier » redonne le lien de l'invitation, qui reste valable.
  it "copie le lien de l'invitation sans le casser, et le montre à sélectionner" do
    record = open_visit
    token = with_tenant(acme) { VisitorLinks.issue!(record, record.visitors.first, "cancel", channel: "email", actor: "mailer").last }
    within("[data-testid='visitor-links'] [data-purpose='cancel']") { click_button "Copier le lien" }
    expect(find("[data-testid='visitor-link-issued']")).to have_content("Lien pour Marie Curie").and have_content("n'a pas été changé")
    expect(find("[data-testid='visitor-link-value']").value).to include("/visit/#{token}?locale=fr")
    expect(page).to have_css("[data-testid='visitor-link-row'] [data-testid='action-feedback']", text: "il reste valable") # à côté du bouton
    expect_accessible("fiche de visite, lien du visiteur")
    visit "/visit/#{token}"
    expect(page).to have_button("Annuler ma venue", disabled: true) # le lien de l'e-mail marche toujours (bouton actif après confirmation)
    check "Je confirme ne pas pouvoir venir"
    expect(page).to have_button("Annuler ma venue", disabled: false)
  end

  it "ouvre le lien sur la page du visiteur, qui annule vraiment sa venue" do
    record = open_visit
    within("[data-testid='visitor-links'] [data-purpose='cancel']") { click_button "Ouvrir le lien" }
    guest = window_opened_by { click_button "Ouvrir et agir en son nom" } # confirmation d'abord (décision du 28/11 19h41)
    within_window(guest) do
      check "Je confirme ne pas pouvoir venir"
      click_button "Annuler ma venue"
      expect(page).to have_css("[data-testid='cancelled']")
    end
    expect(with_tenant(acme) { record.visit_visitors.first.reload.status }).to eq("cancelled")
    expect(with_tenant(acme) { AuditEvent.where(action: "visit_link.shown").last.after_data }).to include("mode" => "open")
  end

  it "ne crée un nouveau lien qu'après confirmation, et annule l'ancien" do
    record = open_visit
    token = with_tenant(acme) { VisitorLinks.issue!(record, record.visitors.first, "cancel", channel: "email", actor: "mailer").last }
    dismiss_confirm { within("[data-testid='visitor-links'] [data-purpose='cancel']") { click_button "Nouveau lien (annule l'ancien)" } }
    expect(with_tenant(acme) { VisitLink.where(revoked_at: nil).count }).to eq(1) # refusé : rien n'a changé
    accept_confirm { within("[data-testid='visitor-links'] [data-purpose='cancel']") { click_button "Nouveau lien (annule l'ancien)" } }
    expect(find("[data-testid='visitor-link-issued']")).to have_content("ne fonctionne plus")
    expect(find("[data-testid='visitor-link-value']").value).not_to include(token)
  end
end
