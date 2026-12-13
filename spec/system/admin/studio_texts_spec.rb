# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (onglet « Textes » du Studio, nommé par la coquille mais absent : relevé revue de code 08/12),
# V2-17/18 (jumeau, brouillon puis Publier), ADM-06 (textes du site), contrat du jumeau et de la publication §8 (twin.push / show).
# Les textes du site (accueil, au revoir, lieu d'attente, consignes, consigne de badge) se saisissent dans le Studio avec
# les champs riches du point 15 ; chaque saisie se voit aussitôt dans la tablette simulée, sur l'écran où elle se lit ;
# « Enregistrer » écrit le brouillon (réglages du site), les tablettes n'en voient rien avant « Publier ».
RSpec.describe "Studio : onglet Textes, aperçu dans la tablette simulée (V2 point 15)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) { VisitorType.install_defaults! }
    site_tenant.update_settings!(texts: { "welcome" => { "fr" => "Bienvenue au siège" } })
  end

  def open_texts
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    expect(page).to have_css(".studio-kiosks")
    within("nav.studio-tabs") { click_button "Textes" }
    expect(page).to have_css("[data-testid='texts-tab']")
  end

  def twin(&)
    within_frame(find("iframe.tablet-twin__screen", wait: 10), &)
  end

  def twin_screen
    twin { find("#kiosk [data-screen]", wait: 10)["data-screen"] }
  end

  def type_in(key, text)
    editor = find("[data-testid='rich-site_text_#{key}'] .ProseMirror")
    editor.click
    editor.send_keys([ :control, "a" ], :backspace, text)
  end

  it "onglet présent dans l'ordre Parcours, Apparence, Textes, mise en page « split », un champ riche par texte du site" do
    open_texts
    expect(all("nav.studio-tabs button").map(&:text)).to eq([ "Parcours", "Apparence", "Textes" ])
    expect(page).to have_css("main.studio-workspace[data-layout='split']")
    %w[welcome farewell waiting_area instructions badge_instructions].each do |key|
      expect(page).to have_css("[data-testid='rich-site_text_#{key}'] .ProseMirror")
    end
    # Texte d'avant (texte brut, sans document) : repris dans l'éditeur.
    expect(page).to have_css("[data-testid='rich-site_text_welcome'] .ProseMirror", text: "Bienvenue au siège")
  end

  it "l'accueil saisi se voit aussitôt dans la tablette simulée, avant tout enregistrement, même avec une mise en page" do
    with_tenant(acme) do # mise en page enregistrée : son bloc « Titre » porte une copie de l'accueil d'alors
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
    end
    open_texts
    twin { expect(page).to have_css("[data-testid='welcome']", text: "Bienvenue au siège", wait: 15) }
    type_in("welcome", "Bonjour et bienvenue")
    expect(twin_screen).to eq("welcome")
    twin { expect(page).to have_css("[data-testid='welcome']", text: "Bonjour et bienvenue", wait: 10) }
    expect(page).to have_button("Enregistrer", disabled: false)
    expect(site_tenant.reload.site_settings.to_h.dig("texts", "welcome", "fr")).to eq("Bienvenue au siège") # rien d'écrit
  end

  it "une consigne montre l'écran de fin de l'arrivée ; Enregistrer l'écrit au brouillon, la tablette publiée n'en voit rien" do
    open_texts
    type_in("instructions", "Gardez votre badge visible")
    10.times { break if twin_screen == "summary"; sleep 0.3 }
    expect(twin_screen).to eq("summary")
    twin { expect(page).to have_css("#kiosk", text: "Gardez votre badge visible", wait: 10) }

    within("[data-testid='texts-tab']") { click_button "Enregistrer" }
    expect(page).to have_css("[data-testid='texts-tab'] [role='status']", text: "Textes enregistrés dans le brouillon")
    expect(site_tenant.reload.site_settings.to_h.dig("texts", "instructions", "fr")).to eq("Gardez votre badge visible")
    expect(page).to have_css("[data-testid='draft-status']", text: /Brouillon modifié/)
  end

  # Geste tôt de relecture2 du 08/12 05h55, M1 : Studio › Textes rouvert, la tablette simulée montrait les textes SANS mise
  # en forme tant qu'on n'avait rien tapé ; la vraie tablette l'avait. Le jumeau reçoit le HTML riche dès l'ouverture.
  it "rouvert après enregistrement : la tablette simulée montre la mise en forme dès l'ouverture, sans rien taper" do
    bold = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Bienvenue " }, { "type" => "text", "text" => "au siège", "marks" => [ { "type" => "bold" } ] }
    ] } ] }
    site_tenant.update_settings!(site_tenant.site_settings.rich_text_changes({ "welcome" => { "fr" => bold } }))
    open_texts
    expect(page).to have_css("[data-testid='rich-site_text_welcome'] .ProseMirror strong", text: "au siège")
    twin { expect(page).to have_css("[data-testid='welcome'] strong", text: "au siège", wait: 10) }
    sleep 1 # aucun envoi tardif ne la retire
    twin { expect(page).to have_css("[data-testid='welcome'] strong", text: "au siège") }
  end

  # Geste tôt de relecture2 du 08/12 05h55, M2, décision d'Axionyx du 08/12 04h56 : un mot ROUGE sur le panneau BLEU de
  # l'accueil (≈ 1,3:1) se publiait sans un mot. L'éditeur avertit sous 4,5:1, mesuré contre le fond de la zone du gabarit
  # affiché ; jamais un refus (Enregistrer reste possible).
  it "couleur de texte peu lisible sur le fond de sa zone du gabarit : avertissement sous le champ, jamais un refus" do
    red = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Bienvenue " },
      { "type" => "text", "text" => "AUJOURD'HUI", "marks" => [ { "type" => "textStyle", "attrs" => { "color" => "red-700" } } ] }
    ] } ] }
    site_tenant.update_settings!(site_tenant.site_settings.rich_text_changes({ "welcome" => { "fr" => red } }))
    with_tenant(acme) do # gabarit à panneau de la couleur de l'entité (bleu par défaut), comme la démo
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
    end
    open_texts
    twin { expect(page).to have_css("[data-testid='welcome'] .rt-c-red-700", text: "AUJOURD'HUI", wait: 15) }
    warning = find("[data-testid='text-contrast-welcome']", wait: 10)
    expect(warning.text).to include("Peu lisible sur ce fond", "AUJOURD'HUI", "4,5:1")
    expect(page).to have_no_css("[data-testid='text-contrast-farewell']")
    type_in("farewell", "Bonne route")
    within("[data-testid='texts-tab']") { click_button "Enregistrer" }
    expect(page).to have_css("[data-testid='texts-tab'] [role='status']", text: "Textes enregistrés dans le brouillon")
  end

  # Réserve du regeste du 08/12 06h23 : après un rechargement, l'avertissement n'apparaissait qu'au clic dans le champ
  # (le jumeau avait mesuré AVANT l'ouverture de l'onglet). Rechargement → onglet Textes → avertissement, sans rien toucher.
  it "rechargement : couleur déjà enregistrée sous 4,5:1, avertissement visible dès l'ouverture de l'onglet, sans clic dans le champ" do
    red = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "AUJOURD'HUI", "marks" => [ { "type" => "textStyle", "attrs" => { "color" => "red-700" } } ] }
    ] } ] }
    site_tenant.update_settings!(site_tenant.site_settings.rich_text_changes({ "welcome" => { "fr" => red } }))
    with_tenant(acme) { KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save! }
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    twin { expect(page).to have_css("[data-testid='welcome'] .rt-c-red-700", wait: 15) } # le jumeau a déjà mesuré
    page.refresh
    twin { expect(page).to have_css("[data-testid='welcome'] .rt-c-red-700", wait: 15) }
    sleep 1 # mesure du jumeau partie avant l'ouverture de l'onglet
    within("nav.studio-tabs") { click_button "Textes" }
    expect(page).to have_css("[data-testid='text-contrast-welcome']", text: "AUJOURD'HUI", wait: 10)
    expect(page.evaluate_script("document.activeElement.closest('.ProseMirror') === null")).to be(true) # aucun champ touché
  end
end
