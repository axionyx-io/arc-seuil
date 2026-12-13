# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15, décision d'Axionyx du 08/12 04h34 : la tablette ne quitte JAMAIS l'application. Dans
# tout HTML riche servi au kiosque (HtmlRenderer kiosk: true, RichText::Translations.kiosk_html), aucun <a> : le texte du
# lien reste en texte normal, son adresse est ajoutée entre parenthèses si le texte ne la montre pas. Ailleurs, le lien reste.
RSpec.describe RichText::HtmlRenderer do
  def link(text, href, bold: false)
    marks = [ { "type" => "link", "attrs" => { "href" => href } } ]
    marks << { "type" => "bold" } if bold
    { "type" => "text", "text" => text, "marks" => marks }
  end

  def doc(*nodes) = RichText::Document.parse({ "type" => "doc", "content" => [ { "type" => "paragraph", "content" => nodes } ] },
                                             profile: :long, context: "privacy")

  def kiosk(document) = Nokogiri::HTML5.fragment(described_class.render(document, kiosk: true))

  it "kiosque : aucun <a>, texte du lien gardé, adresse ajoutée entre parenthèses", :aggregate_failures do
    html = kiosk(doc({ "type" => "text", "text" => "Voir " }, link("notre site", "https://acme.example/"), { "type" => "text", "text" => "." }))
    expect(html.css("a")).to be_empty
    expect(html.at_css("p").text).to eq("Voir notre site (acme.example).")
    expect(html.to_html).not_to include("href")
  end

  it "kiosque : adresse déjà lisible dans le texte → rien d'ajouté ; e-mail sans « mailto: » ; lien mis en forme en deux morceaux", :aggregate_failures do
    expect(kiosk(doc(link("acme.example", "https://acme.example"))).text).to eq("acme.example")
    expect(kiosk(doc(link("Écrire au DPO", "mailto:dpo@acme.example"))).text).to eq("Écrire au DPO (dpo@acme.example)")
    split = kiosk(doc(link("notre ", "https://acme.example/aide"), link("aide", "https://acme.example/aide", bold: true)))
    expect(split.text).to eq("notre aide (acme.example/aide)") # une seule adresse pour le lien entier
    expect(split.css("strong").map(&:text)).to eq([ "aide" ])
  end

  it "hors kiosque (page publique, éditeur) : le lien reste cliquable" do
    html = Nokogiri::HTML5.fragment(described_class.render(doc(link("notre site", "https://acme.example/"))))
    expect(html.at_css("a")["href"]).to eq("https://acme.example/")
  end
end
