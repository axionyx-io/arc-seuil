# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (P4 minimum Word : insérer une image). Contrôle du code de d3eb7b8e (Axionyx,
# mineur l3) : l'image s'ajoute PAR LE BOUTON « Image » du ruban (le champ fichier maison reste masqué), le clic ouvre
# vraiment le choix de fichier du navigateur, et choisir deux fois le même fichier insère deux fois l'image. Défaut
# trouvé par cette épreuve : l'image insérée restait sélectionnée et la suivante la REMPLAÇAIT (1 image au lieu de 2).
RSpec.describe "Éditeur : image ajoutée par le bouton du ruban", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:png) { Rails.root.join("spec/fixtures/files/theme/fond.png").to_s }

  before { map_groups!(acme) }

  def editor = find(".rt-editor .ProseMirror", match: :first)

  # Le clic sur le bouton doit ouvrir le sélecteur de fichiers (événement filechooser de Playwright) ; on y répond.
  def choose_through_button(path)
    page.driver.with_playwright_page do |pw|
      chooser = pw.expect_file_chooser { find(".rt-editor button[aria-label='Image']", match: :first).click }
      chooser.set_files(path)
    end
  end

  it "insère l'image choisie après un clic sur Image, puis la même une seconde fois" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un seul geste, deux insertions et une frappe
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    editor.click
    editor.send_keys("Plan du site")
    # Dans l'éditeur, aucun champ fichier à l'écran : seul le bouton du ruban (l'import Markdown de la page a le sien).
    expect(find(".rt-editor", match: :first)).to have_no_css("input[type=file]", visible: :visible)

    choose_through_button(png)
    expect(editor).to have_css("img", count: 1)
    editor.send_keys("a") # l5 : taper aussitôt après l'insertion n'écrase pas l'image
    expect(editor).to have_css("img", count: 1).and have_css("p", text: /\Aa\z/)
    choose_through_button(png)
    expect(editor).to have_css("img", count: 2)
    # Dans l'éditeur, l'image s'affiche par la route du back-office (les rendus visiteur l'incluent en data:).
    expect(editor.all("img").map { |img| URI(img[:src]).path }).to all(match(%r{\A/app/admin/rich_text/assets/[0-9a-f-]{36}\z}))
    expect(page).to have_no_css(".rt-editor [role=alert]")
  end

  # l9 (geste du 03/12, Axionyx 03h45) : un faux PNG affichait l'alerte brute « HTTP 422 ». Message clair, sans code.
  it "refuse un faux PNG avec un message clair, sans code technique" do
    fake = Rails.root.join("tmp/faux.png")
    File.write(fake, "ceci n'est pas une image")
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    editor.click
    choose_through_button(fake.to_s)
    expect(page).to have_css(".rt-editor [role=alert]", text: "Ce fichier n'est pas une image valide (PNG ou JPEG).")
    expect(page).to have_no_text("HTTP")
    expect(editor).to have_no_css("img")
  ensure
    FileUtils.rm_f(fake)
  end

  # l10 : une vraie photo trop lourde ou trop grande n'est pas « pas une image valide ».
  { "trop lourde" => [ -> { RichTextImageFiles.heavy_png }, "Image trop lourde (5 Mo au plus)." ],
    "trop grande" => [ -> { RichTextImageFiles.png_with_size(ImageBudget::MAX_SIDE + 1, 10) }, "Image trop grande (8000 pixels de côté au plus)." ] }
    .each do |cause, (bytes, message)|
    it "refuse une image #{cause} en le disant" do
      file = Rails.root.join("tmp/photo-#{cause.tr(' ', '-')}.png")
      File.binwrite(file, bytes.call)
      sign_in_through_ui("b.keller")
      click_link "Règlements"
      click_link "Nouveau règlement"
      editor.click
      choose_through_button(file.to_s)
      expect(page).to have_css(".rt-editor [role=alert]", exact_text: message)
      expect(editor).to have_no_css("img")
    ensure
      FileUtils.rm_f(file)
    end
  end

  # Photos de téléphone de 6, 13 et 28 Mio (geste de c6843e1f, Axionyx 04h49, MAJEUR) : au-delà de 6 Mio le
  # plafond des requêtes répondait 413 avant le contrôleur, et l'écran disait « pas pu être ajoutée ». Le navigateur
  # refuse désormais toute image de plus de 5 Mo AVANT l'envoi : « trop lourde », aucune requête.
  it "refuse au bouton les photos de 6, 13 et 28 Mio en les disant trop lourdes, sans rien envoyer" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- trois tailles dans un seul écran
    posts = []
    sign_in_through_ui("b.keller")
    click_link "Règlements"
    click_link "Nouveau règlement"
    page.driver.with_playwright_page { |pw| pw.on("request", ->(r) { posts << r.url if r.method == "POST" && r.url.include?("rich_text/assets") }) }
    editor.click
    [ 6, 13, 28 ].each do |mib|
      file = Rails.root.join("tmp/photo-#{mib}mio.png")
      File.binwrite(file, RichTextImageFiles.heavy_png(mib * 1024 * 1024))
      choose_through_button(file.to_s)
      expect(page).to have_css(".rt-editor [role=alert]", exact_text: "Image trop lourde (5 Mo au plus).")
      FileUtils.rm_f(file)
    end
    expect(editor).to have_no_css("img")
    expect(posts).to eq([])
  end
end
