# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 16 (« uploader un PDF et qu'il le convertit directement […] puis il corrige »), CDC de la V2
# §16 (E1 import dans l'éditeur, P3 fidélité, P4 scanné refusé sans OCR, P5 réconciliation : rien n'est remplacé sans
# choix), M12 (import dans les éditeurs Long, E-mail ET Court).
# Geste entier dans le vrai navigateur, sous la vraie CSP : choisir le PDF par le bouton du ruban (sélecteur de fichiers
# du navigateur), pdf.js lit dans son Worker, l'écran de réconciliation montre le PDF (page dessinée) et le contenu
# repris, « Remplacer » ou « Insérer ici », puis l'enregistrement relu en base. Le serveur ne reçoit jamais le PDF.
RSpec.describe "Import PDF dans l'éditeur (V2 point 16)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:fixtures) { Rails.root.join("spec/fixtures/pdf_import") }
  let!(:policy) do
    with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, title_i18n: { "fr" => "Règlement" }, body_i18n: { "fr" => "Ancien texte." }) }
  end

  before { map_groups!(acme) }

  def choose_pdf(path, within_editor: find(".rt-editor", match: :first))
    page.driver.with_playwright_page do |pw|
      chooser = pw.expect_file_chooser { within_editor.find("[data-testid=rt-import-pdf]").click }
      chooser.set_files(path.to_s)
    end
  end

  # Messages de la console (violations CSP, erreurs) et boîtes de dialogue ouvertes par la page pendant le bloc.
  def watching
    seen = { console: [], dialogs: [] }
    page.driver.with_playwright_page do |pw|
      pw.on("console", ->(msg) { seen[:console] << "#{msg.text} @ #{msg.location}" if %w[error warning].include?(msg.type) })
      pw.on("dialog", ->(dialog) { seen[:dialogs] << dialog.message.tap { dialog.dismiss } })
    end
    yield
    seen
  end

  it "règlement (Long) : PDF réaliste → réconciliation (PDF dessiné, rapport) → Remplacer → enregistré, tableau, listes et image compris" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- geste entier, du PDF à la base
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    seen = watching do
      choose_pdf(fixtures.join("10_reglement_interieur.pdf"))
      dialog = find("[data-testid=pdf-import] [role=dialog][aria-modal=true]", wait: 20)
      expect(dialog).to have_css("h2", text: "Importer « 10_reglement_interieur.pdf »")
      report = find("[data-testid=pdf-report]")
      expect(report).to have_text(/\b(9[5-9]|100) % du texte repris\./)
      expect(report).to have_text("2 page(s), 7 titre(s), 2 liste(s), 1 tableau(x), 1 image(s).")
      expect(report).to have_text("4 lignes d'en-tête ou de pied de page répétées retirées")
      # Volet de gauche : les 2 pages du PDF réellement dessinées (pixels non blancs).
      expect(dialog).to have_css(".pdf-import__source canvas", count: 2)
      inked = page.evaluate_script(<<~JS)
        Array.from(document.querySelectorAll(".pdf-import__source canvas")).map((c) => {
          const d = c.getContext("2d").getImageData(0, 0, c.width, c.height).data;
          let ink = 0; for (let i = 0; i < d.length; i += 4) if (d[i] < 200) ink++; return ink;
        })
      JS
      expect(inked).to all(be > 500)
      expect_accessible("import PDF : écran de réconciliation (V2 point 16)")
      # Volet de droite : déjà modifiable ; on corrige un titre avant de remplacer (« puis il corrige »).
      result = dialog.find(".pdf-import__result .ProseMirror")
      expect(result).to have_css("table td", text: "Lundi à jeudi")
      result.find("h2", text: "Article 4 — Comportement").click
      result.send_keys(:end, " des visiteurs")
      expect(policy_body_text).to include("Ancien texte.") # rien de changé avant le choix
      click_button "Remplacer le texte"
    end
    expect(page).to have_no_css("[data-testid=pdf-import]")
    editor = find(".rt-editor .ProseMirror", match: :first)
    expect(editor).to have_css("h1", text: "Règlement intérieur applicable aux visiteurs")
    expect(editor).to have_css("h2", text: "Article 4 — Comportement des visiteurs")
    expect(editor).to have_css("ul > li", text: "les ateliers de production ;")
    expect(editor).to have_css("ol > li", text: "Il le signe à l'accueil ou sur la tablette.")
    expect(editor).to have_css("table th", text: "Après-midi")
    expect(editor).to have_css("img", count: 1) # le logo, téléversé comme par « Image »
    expect(editor).to have_css("figure.rt-w-25.rt-img-left img") # à sa taille d'origine (geste 08/12 M1), jamais 100 %
    expect(editor).to have_css("strong", text: "Acme SA")
    expect(editor).to have_no_text("Ancien texte.")
    expect(editor).to have_no_text("Acme SA — Règlement intérieur — version 3") # en-tête répété retiré
    click_button "Enregistrer"
    expect(page).to have_css("[data-testid=policy-saved]", text: "Version n°2 créée") # attendre la fin réelle de l'enregistrement
    doc = with_tenant(acme) { Policy.where(kind: "internal").order(:version).last.body_doc_i18n["fr"] }
    types = doc["content"].map { |n| n["type"] }
    expect(types).to include("heading", "bulletList", "orderedList", "table", "image")
    expect(seen[:dialogs]).to eq([])
    expect(seen[:console].grep(/Content Security Policy|Refused to/)).to eq([])
  end

  # Geste relecture2 08/12 (B1) : PDF exporté par LibreOffice d'un .docx ordinaire ; puces en glyphe d'une police symbole.
  it "PDF de traitement de texte (LibreOffice) : vraies listes, aucun « texte illisible », taux et zones d'accord" do # rubocop:disable RSpec/MultipleExpectations -- un import
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    choose_pdf(fixtures.join("15_libreoffice_reglement.pdf"))
    report = find("[data-testid=pdf-report]", wait: 20)
    expect(report).to have_text("100 % du texte repris.")
    expect(page).to have_no_css("[data-testid=pdf-zones]")
    result = find(".pdf-import__result .ProseMirror")
    expect(result).to have_css("ul > li > ul > li", text: "Ne jamais circuler seul dans les ateliers")
    expect(result).to have_css("ol > li", text: "Rejoindre le point de rassemblement, parking nord.")
    expect(result).to have_css("u", text: "rendu au départ").and have_css("em", text: "visible")
    expect(result).to have_css("h1.rt-al-center", text: "Règlement des visiteurs")
    expect(result).to have_no_css("table td:empty")
  end

  # Regeste relecture2 08/12 sur des PDF Word réels : texte recouvert écarté, blanc d'après la position, plat seul en cellule ;
  # jamais « 100 % » tant qu'une zone reste à vérifier.
  it "menu façon Word : texte invisible écarté et signalé, taux plafonné à 99 % avec le doute dit à l'écran" do # rubocop:disable RSpec/MultipleExpectations -- un import
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    choose_pdf(fixtures.join("16_menu_semaine.pdf"))
    report = find("[data-testid=pdf-report]", wait: 20)
    expect(report).to have_text(/9\d % du texte repris/).and have_no_text("100 % du texte repris")
    expect(report).to have_css("[data-testid=pdf-doubt]", text: "vérifiez les zones")
    expect(find("[data-testid=pdf-zones]")).to have_text("Texte invisible dans le PDF, écarté, page 1")
    result = find(".pdf-import__result .ProseMirror")
    expect(result).to have_no_text("00726")
    expect(result).to have_text("(HU) chou rouge").and have_text("(IRL), purée")
    expect(result).to have_css("td p", text: /\ABrocolis\z/)
  end

  def policy_body_text = with_tenant(acme) { Policy.where(kind: "internal").order(:version).last.body("fr") }

  it "e-mail (E-mail) : « Insérer ici » ajoute les consignes sans toucher aux blocs obligatoires ; « Annuler » ne change rien" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- un geste par bouton
    sign_in_through_ui("b.keller")
    visit "/app#/admin/email_templates"
    find("nav.email-list").click_button("Invitation au visiteur")
    editor = find(".rt-editor .ProseMirror")
    blocks = editor.all(".rt-smart-block").size
    expect(blocks).to be > 0
    choose_pdf(fixtures.join("11_consignes_securite.pdf"))
    find("[data-testid=pdf-import]", wait: 20)
    click_button "Annuler"
    expect(page).to have_no_css("[data-testid=pdf-import]")
    expect(editor).to have_no_text("Équipements de protection individuelle")
    editor.find("p", match: :first).click
    choose_pdf(fixtures.join("11_consignes_securite.pdf"))
    find("[data-testid=pdf-import]", wait: 20)
    click_button "Insérer ici"
    expect(editor).to have_css("h2", text: "2. Équipements de protection individuelle")
    expect(editor).to have_css("ul > li > ul > li", text: "retirez les vêtements souillés ;")
    expect(editor.all(".rt-smart-block").size).to eq(blocks)
  end

  it "refus clairs : scanné (pas d'OCR), plus de 10 Mo, pas un PDF, protégé par mot de passe, tronqué ; le texte reste" do # rubocop:disable RSpec/ExampleLength -- trois refus du même geste
    big = Rails.root.join("tmp/gros.pdf")
    File.binwrite(big, "%PDF-1.7\n" + ("0" * (10 * 1024 * 1024)))
    fake = Rails.root.join("tmp/faux.pdf")
    File.write(fake, "<html>pas un PDF</html>")
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    { fixtures.join("90_scanne.pdf") => "Ce PDF est une image numérisée : le texte ne peut pas être repris.",
      big => "Ce PDF est trop lourd : 10 Mo au plus.",
      fake => "Ce fichier n'est pas un PDF lisible.",
      fixtures.join("94_mot_de_passe.pdf") => "Ce PDF est protégé par un mot de passe : enregistrez-en une copie sans mot de passe, puis importez-la.",
      fixtures.join("95_tronque.pdf") => "Ce PDF est incomplet ou endommagé : il ne peut pas être repris fidèlement." }.each do |file, message|
      choose_pdf(file)
      expect(page).to have_css("[data-testid=pdf-error]", exact_text: message, wait: 20)
      expect(page).to have_no_css("[data-testid=pdf-import]")
    end
    expect(find(".rt-editor .ProseMirror", match: :first)).to have_text("Ancien texte.")
  ensure
    FileUtils.rm_f([ big, fake ].compact)
  end

  it "PDF mixte et bombe d'image : page scannée signalée et non reprise ; image géante comptée, jamais décodée, onglet vivant" do # rubocop:disable RSpec/MultipleExpectations -- deux PDF du même geste
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    choose_pdf(fixtures.join("92_mixte.pdf"))
    expect(find("[data-testid=pdf-zones]", wait: 20)).to have_text("Page 2 : image numérisée, non reprise")
    expect(find(".pdf-import__result .ProseMirror")).to have_text("Cette page est en texte").and have_no_css("img")
    click_button "Annuler"
    choose_pdf(fixtures.join("93_bombe_image.pdf"))
    expect(find("[data-testid=pdf-oversized]", wait: 20)).to have_text("1 image trop grande (plus de 16 millions de pixels) non reprise")
    expect(find(".pdf-import__result .ProseMirror")).to have_text("Texte avec une image geante")
    expect(page.evaluate_script("1 + 1")).to eq(2) # l'onglet répond
  end

  it "PDF piégé (JavaScript à l'ouverture) : texte repris, aucune boîte de dialogue, aucune requête vers l'extérieur" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/policies/#{policy.public_id}"
    requests = []
    page.driver.with_playwright_page { |pw| pw.on("request", ->(req) { requests << req.url }) }
    seen = watching do
      choose_pdf(fixtures.join("91_piege_js.pdf"))
      expect(find("[data-testid=pdf-import] .pdf-import__result", wait: 20)).to have_text("Texte du piège JavaScript")
    end
    expect(seen[:dialogs]).to eq([])
    expect(requests.grep(/example\.invalid/)).to eq([])
    find("[data-testid=pdf-import] [role=dialog]").send_keys(:escape)
    expect(page).to have_no_css("[data-testid=pdf-import]")
    expect(page).to have_css("[data-testid=rt-import-pdf]:focus") # Échap = Annuler, focus rendu au bouton
  end
end
