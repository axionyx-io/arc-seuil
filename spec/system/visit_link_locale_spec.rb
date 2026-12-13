# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13 (contrôle qualité du 28/11, Axionyx 20h36), VIS-05.
# Page du visiteur : ouverte en allemand pour un visiteur dont la langue gardée est l'allemand ; sélecteur de langue
# accessible (≥ 44 px) ; le choix « English » recharge la page en anglais, est gardé pour les envois suivants et annoncé
# (« We will write to you in English from now on. », zone aria-live, jamais au chargement simple) ; un
# règlement sans version anglaise porte la mention de la langue affichée.
RSpec.describe "Page du visiteur dans sa langue (ADM-13)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  it "s'ouvre en allemand, bascule en anglais (gardé) et signale le règlement affiché en repli" do
    invited = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité", "de" => "Sicherheit" },
                      body_i18n: { "fr" => "Casque obligatoire", "de" => "Helm Pflicht" })
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: visit, locale: "de", visitor: create(:visitor, first_name: "Hans", last_name: "Muster"))
    end
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign").last }
    visit "/visit/#{token}"
    expect(page).to have_content("Hausordnung vorab unterzeichnen").and have_content("Sicherheit")
    expect(page).to have_no_css("[data-testid='policy-fallback']")
    within("[data-testid='guest-languages']") do
      expect(page).to have_css("button[aria-current='true']", text: "Deutsch")
      sizes = all("button").map { |b| b.evaluate_script("[this.getBoundingClientRect().width, this.getBoundingClientRect().height]") }
      expect(sizes).to all(satisfy { |w, h| w >= 44 && h >= 44 })
    end
    expect_accessible("Page du visiteur en allemand avec le choix de la langue")

    within("[data-testid='guest-languages']") { click_button "English" }
    expect(page).to have_content("Sign the house rules in advance")
    expect(page).to have_css("[data-testid='policy-fallback']", text: "This policy only exists in Français")
    expect(page).to have_content("Sécurité")
    expect(with_tenant(acme) { [ invited.reload.locale, invited.visitor.reload.locale ] }).to eq(%w[en en])
    expect_accessible("Page du visiteur en anglais, règlement en repli")
  end

  it "annonce la langue gardée dans la nouvelle langue, après le choix seulement (zone aria-live)" do
    token = with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: VisitorType.install_defaults!.first, scheduled_at: 2.days.from_now)
      vv = create(:visit_visitor, visit: visit, locale: "de", visitor: create(:visitor, first_name: "Hans", last_name: "Muster"))
      VisitLink.issue!(visit: visit, visitor: vv.visitor, purpose: "sign").last
    end
    visit "/visit/#{token}"
    live = "[data-testid='language-saved'][aria-live='polite']"
    expect(page).to have_css(live, exact_text: "", visible: :all) # chargement simple : rien d'annoncé
    within("[data-testid='guest-languages']") { click_button "English" }
    expect(page).to have_css(live, text: "We will write to you in English from now on.")
    expect(page).to have_current_path(/\?locale=en\z/, url: true) # marque retirée : un rechargement ne la redit pas
    within("[data-testid='guest-languages']") { click_button "Français" }
    expect(page).to have_css(live, text: "Nous vous écrirons désormais en français.")
  end
end
