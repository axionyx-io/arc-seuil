# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (revue de code pi15-m2, Axionyx 08/12 03h41) : une variable sans valeur (prénom d'un
# visiteur sans rendez-vous, KIO-09) ne laisse ni double espace ni espace devant la ponctuation, et les rendus texte, HTML,
# e-mail et PDF lisent le MÊME arbre élagué. Un document dont toutes les variables ont une valeur est rendu à l'identique.
RSpec.describe RichText::Renderer do
  def para(*nodes) = { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => nodes } ] }
  def text(value, bold: false) = { "type" => "text", "text" => value, **(bold ? { "marks" => [ { "type" => "bold" } ] } : {}) }
  def var(key) = { "type" => "variable", "attrs" => { "key" => key } }
  def doc(*nodes) = RichText::Document.parse(para(*nodes), profile: :short, context: "site_text.badge_instructions")

  let(:badge) { doc(text("Bonjour "), var("visitor.first_name"), text(", badge visible ; "), var("host.name"), text(" vous attend.")) }

  it "retire la variable vide et l'espace qui l'isolait, en texte comme en HTML et en e-mail", :aggregate_failures do
    values = { "host.name" => "David Favre" }
    expect(RichText::TextRenderer.render(badge, values: values)).to eq("Bonjour, badge visible ; David Favre vous attend.")
    html = Nokogiri::HTML5.fragment(RichText::HtmlRenderer.render(badge, values: values))
    expect(html.text).to eq("Bonjour, badge visible ; David Favre vous attend.")
    expect(Nokogiri::HTML5.fragment(RichText::EmailRenderer.render(badge, values: values)).text.strip).to eq("Bonjour, badge visible ; David Favre vous attend.")
  end

  it "variable en tête, en fin, ou deux vides de suite : jamais d'espace double ni orphelin", :aggregate_failures do
    expect(RichText::TextRenderer.render(doc(var("visitor.first_name"), text(" bienvenue.")))).to eq("bienvenue.")
    expect(RichText::TextRenderer.render(doc(text("Merci "), var("visitor.first_name")))).to eq("Merci")
    expect(RichText::TextRenderer.render(doc(text("Merci "), var("visitor.first_name"), text(" "), var("visitor.name"), text(" !"))))
      .to eq("Merci !")
    expect(RichText::TextRenderer.render(doc(text("A "), var("host.name"), text(" B")))).to eq("A B")
  end

  it "toutes les valeurs présentes : rendu inchangé, mise en forme gardée", :aggregate_failures do
    values = { "visitor.first_name" => "Léa", "host.name" => "David Favre" }
    expect(RichText::TextRenderer.render(badge, values: values)).to eq("Bonjour Léa, badge visible ; David Favre vous attend.")
    bold = doc(text("Bonjour ", bold: true), var("visitor.first_name"), text("."))
    expect(Nokogiri::HTML5.fragment(RichText::HtmlRenderer.render(bold)).css("strong").map(&:text)).to eq([ "Bonjour" ])
  end
end
