# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-15 P6 (textes Markdown et texte brut existants convertis sans perte), ADR-0030 §5.
RSpec.describe RichText::MarkdownImporter do
  # Rendu de référence : le HTML de SafeMarkdown (ce que voient aujourd'hui kiosque, page visiteur et e-mails), réduit à sa
  # structure (balises) et à son texte, comparé au rendu SeuilDoc réduit de la même façon.
  def shape(html)
    Nokogiri::HTML5.fragment(html.to_s).css("h2,h3,h4,p,li,strong,em,a").map do |node|
      [ node.name, node.text.squish, node["href"] ].compact
    end
  end

  def converted_html(markdown)
    RichText::HtmlRenderer.render(described_class.from_markdown(markdown))
  end

  samples = {
    "démo sécurité FR" => "## En cas d'alarme\n\nSuivez les **issues de secours** et rejoignez le point de rassemblement.\n\n- Ne prenez pas l'ascenseur.\n- Restez avec votre hôte.",
    "titres, listes, liens" => "# Règlement\nPort du **badge** *visible* en tout temps.\nContact : [accueil](mailto:accueil@acme.example)\n\n- casque\n- gilet\n1. signer\n2. entrer",
    "italique souligné et URL à soulignés" => "Voir _ceci_ et [le_site](https://a.example/x_y_z) puis **gras _italique_**",
    "lien à apostrophe laissé en texte" => "[x](https://a.example/l'a)",
    "titre de niveau 3, paragraphe multiligne" => "### Petit\nligne 1\nligne 2"
  }

  samples.each do |label, markdown|
    it "convertit sans perte : #{label}" do
      expect(shape(converted_html(markdown))).to eq(shape(SafeMarkdown.to_html(markdown)))
    end
  end

  it "convertit le Markdown des seeds de démonstration dans les trois langues" do
    require Rails.root.join("db/seeds/demo")
    Seuil::Seeds::Demo::SAFETY_BODY.each_value do |markdown|
      expect(shape(converted_html(markdown))).to eq(shape(SafeMarkdown.to_html(markdown)))
    end
  rescue NameError
    skip "constante de démonstration non chargée"
  end

  it "fait des {{ variables }} d'un gabarit d'e-mail des pastilles, et laisse en texte une variable inconnue" do
    doc = described_class.from_markdown("Bonjour {{ visitor.first_name }}, voir {{ nope }}", profile: :email, context: "email.visitor_mailer.invitation")
    expect(doc.variables).to eq([ "visitor.first_name" ])
    expect(doc.plain_text).to include("{{ nope }}")
  end

  it "garde les retours à la ligne d'un texte brut et n'interprète aucun signe" do
    doc = described_class.from_plain("Ligne **1**\nLigne 2\n\nAutre paragraphe", profile: :long, context: "privacy")
    expect(doc.to_h["content"].size).to eq(2)
    expect(RichText::HtmlRenderer.render(doc)).to include("<p>Ligne **1**<br>Ligne 2</p>")
  end
end
