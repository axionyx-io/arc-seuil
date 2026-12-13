# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-17 + point 15 « tous les textes » (Axionyx 08/12 04h32 et 06h47) : bloc « Texte » de l'accueil
# en texte riche, profil « layout » = Court SANS taille, police, alignement ni retrait (ceux-là restent aux props du bloc
# dans Apparence), sans surlignage ; contexte « layout_text » (nom de l'entité, nom du site). Refus explicites, jamais
# une mise en forme perdue en silence ; les autres profils inchangés.
# Profil « layout » du bloc Texte de l'accueil.
RSpec.describe RichText::Document, ".parse" do
  def doc(*inline, attrs: nil)
    paragraph = { "type" => "paragraph", "content" => inline }
    paragraph["attrs"] = attrs if attrs
    { "type" => "doc", "content" => [ paragraph ] }
  end

  def text(value, *marks) = { "type" => "text", "text" => value, "marks" => marks.presence }.compact
  def parse(input, profile: "layout", context: "layout_text") = RichText::Document.parse(input, profile: profile, context: context)

  def errors_of(input, **options)
    parse(input, **options)
    []
  rescue RichText::Document::Invalid => e
    e.errors
  end

  it "accepte gras, italique, souligné, couleur, lien et les données de l'entité et du site" do
    input = doc(text("Bienvenue ", { "type" => "bold" }, { "type" => "italic" }),
                { "type" => "variable", "attrs" => { "key" => "tenant.name" } },
                text(" ici", { "type" => "underline" }, { "type" => "textStyle", "attrs" => { "color" => "red-700" } }),
                text(" site", { "type" => "link", "attrs" => { "href" => "https://acme.example" } }))
    expect(parse(input).to_h["content"].first["content"].size).to eq(4)
  end

  it "refuse taille et police (textStyle), alignement et retrait (paragraphe), surlignage, titres et listes" do
    expect(errors_of(doc(text("a", { "type" => "textStyle", "attrs" => { "size" => RichText::Schema.sizes.keys.last } }))))
      .to include("rich_text.bad_attr:textStyle.size")
    expect(errors_of(doc(text("a", { "type" => "textStyle", "attrs" => { "font" => RichText::Schema.fonts.keys.last } }))))
      .to include("rich_text.bad_attr:textStyle.font")
    expect(errors_of(doc(text("a"), attrs: { "textAlign" => "center" }))).to include("rich_text.bad_attr:paragraph.textAlign")
    expect(errors_of(doc(text("a"), attrs: { "indent" => 1 }))).to include("rich_text.bad_attr:paragraph.indent")
    expect(errors_of(doc(text("a", { "type" => "highlight", "attrs" => { "color" => "yellow" } })))).to include("rich_text.mark_not_allowed:highlight")
    heading = { "type" => "doc", "content" => [ { "type" => "heading", "attrs" => { "level" => 2 }, "content" => [ text("a") ] } ] }
    expect(errors_of(heading)).to include("rich_text.node_not_allowed:heading")
  end

  it "borne le texte visible à 280 caractères (KioskLayoutDocument::TEXT_MAX du bloc texte) et n'admet que ses données" do
    expect(RichText::Schema.profile("layout").fetch("text_chars")).to eq(KioskLayoutDocument::TEXT_MAX.fetch("text"))
    expect(errors_of(doc(text("a" * 281)))).to include("rich_text.too_long")
    expect(RichText::Schema.context_variables("layout_text")).to eq(%w[tenant.name site.name])
    expect(errors_of(doc({ "type" => "variable", "attrs" => { "key" => "visitor.name" } }))).not_to be_empty
  end

  it "les autres profils gardent taille, police, alignement et retrait" do
    input = doc(text("a", { "type" => "textStyle", "attrs" => { "size" => RichText::Schema.sizes.keys.last, "font" => RichText::Schema.fonts.keys.last } }),
                attrs: { "textAlign" => "center", "indent" => 1 })
    expect(errors_of(input, profile: "short", context: "site_text.welcome")).to eq([])
    expect(errors_of(input, profile: "long", context: "policy")).to eq([])
  end
end
