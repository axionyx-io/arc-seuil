# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §4.5 : aucune charge XSS ne traverse le rendu d'un règlement.
RSpec.describe SafeMarkdown do
  let(:xss) do
    [
    "<script>alert(1)</script>",
    %(<img src=x onerror="alert(2)">),
    "[clic](javascript:alert(3))",
    %([clic](https://ok.example" onmouseover="alert(4))),
    "<iframe src='https://evil.example'></iframe>",
    %(<a href="javascript:alert(5)">x</a>),
    "<style>body{display:none}</style>",
      "**<svg onload=alert(6)>**"
    ]
  end

  it "rend la grammaire restreinte : titres, paragraphes, listes, gras, italique, liens sûrs" do
    html = described_class.to_html(<<~MD)
      # Règlement
      Port du **badge** *visible* en tout temps.
      Contact : [accueil](mailto:accueil@acme.example)

      - casque
      - gilet
      1. signer
      2. entrer
    MD
    expect(html).to include("<h2>Règlement</h2>", "<strong>badge</strong>", "<em>visible</em>", "<ul><li>casque</li><li>gilet</li></ul>",
                            "<ol><li>signer</li><li>entrer</li></ol>", %(<a href="mailto:accueil@acme.example" rel="noopener noreferrer">accueil</a>))
  end

  it "neutralise chaque charge XSS classique" do
    xss.each do |payload|
      html = described_class.to_html("Avant\n\n#{payload}\n\nAprès")
      nodes = Nokogiri::HTML5.fragment(html).css("*")
      # La charge peut rester lisible comme TEXTE échappé ; elle ne doit jamais devenir élément ni attribut.
      expect(nodes.map(&:name) - SafeMarkdown::TAGS).to be_empty, "#{payload} → #{html}"
      attributes = nodes.flat_map { |n| n.attributes.values }
      expect(attributes.map(&:name) - %w[href rel]).to be_empty, "#{payload} → #{html}"
      expect(attributes.select { |a| a.name == "href" }.map(&:value)).to all(match(%r{\A(https?://|mailto:)}))
      expect(html).not_to match(/<(script|img|iframe|style|svg)/i)
    end
  end

  it "prépare le texte Prawn sans balise étrangère" do
    expect(described_class.inline_prawn("**gras** <b>brut</b> [lien](https://acme.example)")).to eq(
      %(<b>gras</b> &lt;b&gt;brut&lt;/b&gt; <link href="https://acme.example">lien</link>)
    )
  end

  it "n'applique pas l'emphase à l'intérieur d'une adresse (relecture b04)" do
    html = described_class.to_html("[doc](https://a.example/_v_/x*y*z) et _ceci_")
    expect(html).to include(%(href="https://a.example/_v_/x*y*z")).and include("<em>ceci</em>")
  end
end
