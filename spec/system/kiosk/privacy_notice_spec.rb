# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-03 — sur iPad, l'écran d'identité (saisie des données) donne accès au texte de
# confidentialité de l'entité visitée, dans la langue choisie ; contrôle tactile ≥ 44 px, police ≥ 18 px (CDC §7.5).
RSpec.describe "Kiosque : information de confidentialité sur iPad (RGPD-03)", type: :system do
  let(:acme) do
    create(:tenant, :acme, locales: %w[fr de], privacy_text: { "fr" => "Acme traite vos données pour la sécurité du site.",
                                                                "de" => "Acme verarbeitet Ihre Daten für die Sicherheit." })
  end
  let(:site) { create(:site, tenants: [ acme ]) }

  before do
    driven_by :ipad_landscape
    with_tenant(acme) { VisitorType.install_defaults! }
  end

  def privacy_on_identity(language, button_label)
    click_button language if page.has_button?(language, wait: 1)
    find("[data-action=unannounced]").click
    find("[data-type=visitor]").click
    expect(page).to have_css("[data-screen=identity]")
    expect(page).to have_no_css("[data-testid=privacy-text]")
    click_button button_label
    find("[data-testid=privacy-text]").text
  end

  it "affiche le texte de l'entité dans la langue du visiteur, avec un bouton tactile lisible" do
    activate_kiosk(create(:kiosk, site: site))
    expect(privacy_on_identity("Français", "Confidentialité : comment vos données sont traitées"))
      .to eq("Acme traite vos données pour la sécurité du site.")
    size = page.evaluate_script("(() => { const b = document.querySelector('.kiosk-privacy__toggle').getBoundingClientRect();
      return [b.height, parseFloat(getComputedStyle(document.querySelector('.kiosk-privacy__toggle')).fontSize)]; })()")
    expect(size).to satisfy { |(height, font)| height >= 44 && font >= 18 }
    visit "/kiosk"
    expect(privacy_on_identity("Deutsch", "Datenschutz: wie Ihre Daten verarbeitet werden")).to eq("Acme verarbeitet Ihre Daten für die Sicherheit.")
  end

  def privacy_with_list
    para = ->(text) { { "type" => "paragraph", "content" => [ { "type" => "text", "text" => text } ] } }
    list = { "type" => "bulletList", "content" => [ "point un", "point deux" ].map { |item| { "type" => "listItem", "content" => [ para.(item) ] } } }
    { "type" => "doc", "content" => [ para.("Vos données sont traitées par Acme."), list ] }
  end

  # Mesures du texte de confidentialité ouvert : alignements, retrait des puces et largeur, en em.
  def privacy_layout
    page.evaluate_script(<<~JS)
      (() => {
          const box = document.querySelector("[data-testid=privacy-text]");
          const p = box.querySelector("p"), ul = box.querySelector("ul"), li = box.querySelector("li");
          const range = document.createRange(); range.selectNodeContents(li.querySelector("p") || li);
          const fontSize = parseFloat(getComputedStyle(box).fontSize);
          return { align: getComputedStyle(p).textAlign, liAlign: getComputedStyle(li.querySelector("p") || li).textAlign,
                   indent: (range.getBoundingClientRect().left - ul.getBoundingClientRect().left) / fontSize,
                   width: box.getBoundingClientRect().width / fontSize };
        })()
    JS
  end

  # Geste tôt de relecture2 du 08/12 (point 15) : sur l'accueil en gabarit, le texte riche ouvert sur place était CENTRÉ
  # (zone centrée), puces loin des mots. Texte de lecture : aligné à gauche, puces collées, largeur de lecture bornée.
  it "accueil en gabarit : confidentialité riche ouverte sur place, alignée à gauche, puces collées aux mots" do
    site_tenant = site.site_tenant_for(acme)
    with_tenant(acme) do
      acme.assign_privacy_documents({ "fr" => privacy_with_list }).save!
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
    end
    KioskPublication.publish!(site_tenant, author: nil)
    activate_kiosk(create(:kiosk, site: site))
    click_button "Confidentialité : comment vos données sont traitées"
    expect(page).to have_css("[data-testid=privacy-text] li", text: "point deux")
    shown = privacy_layout
    expect(shown["align"]).to be_in(%w[start left])
    expect(shown["liAlign"]).to be_in(%w[start left])
    expect(shown["indent"]).to be <= 2 # puce et mot côte à côte (centré : plusieurs em)
    expect(shown["width"]).to be <= 40 * 16 / 18.0 + 0.5 # largeur de lecture (40rem)
  end
end
