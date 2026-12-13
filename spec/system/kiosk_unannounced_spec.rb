# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Kiosque : arrivée sans rendez-vous en FR, DE et EN (KIO-04, KIO-02)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    site.site_tenant_for(acme).update_settings!(texts: { "waiting_area" => { "fr" => "Salon du rez", "de" => "Lounge EG", "en" => "Ground-floor lounge" } })
  end

  {
    "fr" => [ "Français", "Je n'ai pas de rendez-vous", "Visiteur", "Prénom", "Nom", "Continuer", "David Favre est prévenu·e", "Salon du rez" ],
    "de" => [ "Deutsch", "Ich habe keinen Termin", "Besucher", "Vorname", "Nachname", "Weiter", "David Favre wurde über Ihre Ankunft informiert", "Lounge EG" ],
    "en" => [ "English", "I don't have an appointment", "Visitor", "First name", "Last name", "Continue", "David Favre has been told", "Ground-floor lounge" ]
  }.each do |locale, (language, unannounced, type, first, last, continue, told, place)|
    it "enregistre Marie Curie pour David Favre (#{locale})" do
      code = create(:kiosk, site: site).issue_activation_code!
      visit "/kiosk"
      fill_in "code", with: code
      click_button "Activer"
      click_button language
      click_button unannounced
      click_button type
      fill_in first, with: "Marie"
      fill_in last, with: "Curie"
      click_button continue
      fill_in(find("#host-query")[:id], with: "Fav")
      click_button "David Favre"
      expect(page).to have_css("[data-testid='summary']", text: told)
      expect(page).to have_content(place)
      expect(with_tenant(acme) { CheckIn.sole.visitor.full_name }).to eq("Marie Curie")
    end
  end
end
