# frozen_string_literal: true

# Bloc « Texte » de l'accueil en texte riche (V2-17, point 15 « tous les textes », partage Axionyx 08/12 06h47) : le
# Studio l'ajoute, l'éditeur (profil « layout » : ni taille, ni police, ni alignement, ni surlignage) le met en forme,
# la tablette simulée le montre aussitôt (HTML kiosk_html du serveur), puis la vraie tablette après Enregistrer et
# Publier. Exemples partagés par Chromium, Safari (WebKit) et Firefox.
RSpec.shared_examples "bloc Texte riche de l'accueil, du Studio à la tablette" do
  let(:acme) { create(:tenant, :acme, colors: { "primary" => "#1f6f78" }) }
  let!(:site) { create(:site, name: "Siège Acme", tenants: [ acme ], time_zone: "Europe/Zurich") }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      KioskLayout.draft_for(site_tenant).tap { |layout| layout.document = KioskLayoutDocument.from_theme(site_tenant) }.save!
      KioskPublication.publish!(site_tenant.reload, author: nil)
    end
    page.current_window.resize_to(1440, 1000)
  end

  def twin(&) = within_frame(find("iframe.tablet-twin__screen", wait: 10), &)

  def add_bold_text(words)
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    within("nav.studio-tabs") { click_button "Apparence" }
    click_button "Ajouter un texte"
    within("[data-testid='appearance-text-block']") do
      editor = find(".ProseMirror")
      editor.click
      editor.send_keys(words)
      editor.send_keys([ :control, "a" ])
      click_button "Gras"
    end
  end

  def text_block_of_draft
    with_tenant(acme) { KioskLayout.draft_for(site_tenant).document["blocks"].find { |b| b["kind"] == "text" } }
  end

  it "ajouter un texte, le mettre en gras : la tablette simulée le montre aussitôt ; ni taille, ni police, ni alignement, ni surlignage" do
    add_bold_text("Accueil au 2e étage")
    expect(page).to have_css("[data-testid='arrange-status']", text: "Texte ajouté : Zone principale, en dernier.", visible: :all)
    within("[data-testid='appearance-text-block']") do
      expect(page).to have_no_css("select[aria-label='Taille'], select[aria-label='Police']")
      expect(page).to have_no_button("Centrer")
      expect(page).to have_no_button("Surlignage")
      expect(page).to have_no_button(/Importer un PDF/) # jamais dans le bloc Texte
    end
    twin { expect(page).to have_css(".kiosk-screen--layout [data-block='text'] .kiosk-rich strong", text: "Accueil au 2e étage", wait: 10) }
    expect(text_block_of_draft).to be_nil # rien d'enregistré avant « Enregistrer »
  end

  it "Enregistrer écrit le document et le texte brut ; après Publier, la vraie tablette montre le texte en gras, sans lien" do
    add_bold_text("Accueil au 2e étage")
    click_button "Enregistrer"
    expect(page).to have_css("[data-testid='appearance-tab'] [role='status']", text: "Brouillon enregistré")
    block = text_block_of_draft
    expect([ block["text"], block.dig("doc", "fr", "content", 0, "content", 0, "marks") ]).to eq([ { "fr" => "Accueil au 2e étage" }, [ { "type" => "bold" } ] ])
    with_tenant(acme) { KioskPublication.publish!(site_tenant.reload, author: nil) }
    page.current_window.resize_to(1024, 768)
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_css(".kiosk-screen--layout [data-zone='main'] [data-block='text'] .kiosk-rich strong", text: "Accueil au 2e étage")
    expect(page).to have_no_css(".kiosk-screen--layout [data-block='text'] a")
  end

  # Axionyx 08/12 08h44 (réserve forte du geste de 69e472e7 : « rouge foncé » sur le bleu, ≈ 1,0:1, sans alerte) : bloc
  # « Texte » déjà en rouge foncé dans la colonne colorée (fond changé après coup) ; signalé par le Studio et avant de
  # publier ; dans l'éditeur, avertissement, couleur illisible désactivée avec sa raison ; compteur, 281e caractère refusé.
  def seed_dark_red_text_in_aside
    doc = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => "Accueil", "marks" => [ { "type" => "textStyle", "attrs" => { "color" => "red-900" } } ] } ] } ] }
    with_tenant(acme) do
      layout = KioskLayout.draft_for(site_tenant)
      document = layout.document.deep_dup
      document["blocks"] << { "id" => "text", "kind" => "text", "props" => { "align" => "center", "size" => "m" }, "text" => { "fr" => "Accueil" }, "doc" => { "fr" => doc } }
      document["orientations"].each_value { |orientation| orientation["zones"]["aside"] << "text" }
      layout.update!(document: document)
    end
  end

  it "texte rouge foncé sur la colonne colorée : signalé (Studio, éditeur, avant de publier), couleur illisible désactivée, 280 caractères au plus" do
    seed_dark_red_text_in_aside
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Studio de la tablette" }
    expect(page).to have_css("[data-testid='text-block-contrast-twin']", text: "« Accueil »", wait: 15)
    within("nav.studio-tabs") { click_button "Apparence" }
    expect(page).to have_css("[data-testid='text-block-contrast']", text: "« Accueil » est illisible sur le fond de sa zone")
    within("[data-testid='appearance-text-block']") do
      expect(page).to have_css("[data-testid='rt-counter']", text: "7 / 280 caractères")
      click_button "Couleur du texte"
      expect(page).to have_css("button.rt-swatch[data-color='red-900'][disabled]")
      expect(find("button.rt-swatch[data-color='red-900']")["aria-label"]).to include("illisible sur le fond de cette zone")
      find(".ProseMirror").click
      find(".ProseMirror").send_keys(:end, "x" * 280)
      expect(page).to have_css("[data-testid='rt-counter']", text: "280 / 280 caractères")
    end
    click_button "Publier…"
    expect(page).to have_css("[data-testid='publish-warnings']", text: "« Accueil »")
  end
end
