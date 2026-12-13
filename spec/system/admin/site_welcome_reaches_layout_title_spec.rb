# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-06 (accueil du site), V2-17 (titre de l'accueil en gabarit), V2-18 (brouillon puis Publier),
# KIO-01. Non-régression (qualification du 08/12 08h02, tranché par Axionyx à 08h05) : depuis le lot 4 F (c50096d6), le
# bloc « Titre » d'une mise en page ENREGISTRÉE portait une copie de l'accueil prise à sa création et la tablette
# l'affichait ; un accueil modifié ensuite sur la fiche du site restait invisible, au jumeau comme sur la tablette publiée.
# Corrigé par f4d21fcd (patch 95668f61) : la tablette montre l'accueil du SITE quand il est saisi.
RSpec.describe "Accueil modifié sur la fiche du site : jumeau et tablette publiée (non-régression)", :roles, type: :system do
  include KioskHelpers

  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    site_tenant.update_settings!(texts: { "welcome" => { "fr" => "Bienvenue au siège" } })
  end

  def type_welcome_on_site_card(text)
    visit "/app#/admin/sites/#{site.public_id}"
    editor = find("[data-testid='rich-welcome'] .ProseMirror", text: "Bienvenue au siège", wait: 15)
    editor.click
    editor.send_keys([ :control, "a" ], :backspace, text)
    click_button "Enregistrer"
    expect(page).to have_content("Modifications enregistrées.")
  end

  { "mise en page enregistrée" => true, "sans mise en page" => false }.each do |label, saved_layout|
    it "#{label} : le nouvel accueil se voit au jumeau du Studio, puis sur la tablette après publication" do
      with_tenant(acme) do
        if saved_layout # son bloc « Titre » porte une copie de l'accueil d'alors
          KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
        end
        KioskPublication.publish!(site_tenant, author: nil)
      end
      sign_in_through_ui("b.keller")
      type_welcome_on_site_card("Accueil modifié")

      visit "/app#/admin/studio"
      expect(page).to have_css("[data-testid='draft-status']", text: "Brouillon modifié — non publié", wait: 15)
      within_frame(find("iframe.tablet-twin__screen", wait: 10)) do
        expect(page).to have_css("[data-testid='welcome']", text: "Accueil modifié", wait: 15)
      end

      with_tenant(acme) { KioskPublication.publish!(SiteTenant.find(site_tenant.id), author: nil) }
      Capybara.using_session(:tablette) do
        activate_kiosk(kiosk)
        expect(page).to have_css("[data-testid='welcome']", text: "Accueil modifié", wait: 15)
        expect(page).to have_no_css("[data-testid='welcome']", text: "Bienvenue au siège")
      end
    end
  end
end
