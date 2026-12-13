# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-06, KIO-01 (refonte visuelle 27/11, point 23 : un client téléverse son logo officiel par
# l'écran). Trou relevé en téléversant un logo réel exporté par Illustrator : les couleurs y sont portées par une
# feuille <style> à classes (.st0{fill:#FFFFFF;}) ; l'assainisseur retire <style> (à raison : échappements CSS), et le
# logo s'affichait NOIR au kiosque. Les règles de classe SIMPLES aux propriétés de peinture sûres sont recopiées en
# attributs de présentation avant le retrait de la feuille ; tout le reste de la feuille est ignoré.
RSpec.describe SvgSanitizer do
  def paths(svg) = Nokogiri::XML(svg).xpath("//*[local-name()='path']")

  let(:illustrator) do
    <<~SVG
      <?xml version="1.0" encoding="utf-8"?>
      <svg version="1.1" id="Calque_1" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 183 55" style="enable-background:new 0 0 183 55;" xml:space="preserve">
      <style type="text/css">
      \t.st0{fill:#FFFFFF;}
      \t.st1{fill:#1E9183;stroke:#000;stroke-width:0.5}
      </style>
      <title>logo</title>
      <path class="st0" d="M2,1h52v10H2z"/>
      <path class="st1 st0" d="M2,21h52v10H2z"/>
      <path class="st1" fill="#123456" d="M2,41h52v10H2z"/>
      </svg>
    SVG
  end

  it "recopie les couleurs des classes en attributs, sans garder la feuille de style" do
    clean = described_class.call(illustrator)
    expect(clean).not_to include("<style", "enable-background")
    first, second, third = paths(clean).to_a
    expect(first["fill"]).to eq("#ffffff")
    expect([ second["fill"], second["stroke"], second["stroke-width"] ]).to eq([ "#ffffff", "#000", "0.5" ]) # la dernière classe gagne
    expect(third["fill"]).to eq("#123456") # un attribut déjà posé n'est jamais écrasé
  end

  it "ignore tout ce qui n'est pas une règle de classe simple aux valeurs de peinture sûres" do
    trapped = <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">
      <style>
        @import url(https://evil.example/a.css);
        .a{fill:url(https://evil.example/x)} .b{fill:expression(alert(1))} .c{background:url(javascript:alert(2))}
        path.d{fill:#ff0000} #e{fill:#00ff00} .f{fill:#0000ff;filter:url(#x)} .g{fill:red}
      </style>
      <path class="a" d="M0 0h1v1z"/><path class="b" d="M0 0h1v1z"/><path class="c" d="M0 0h1v1z"/>
      <path class="d" d="M0 0h1v1z"/><path id="e" d="M0 0h1v1z"/><path class="f" d="M0 0h1v1z"/><path class="g" d="M0 0h1v1z"/>
      </svg>
    SVG
    clean = described_class.call(trapped)
    expect(clean).not_to include("evil.example", "expression", "javascript:", "background", "filter", "<style")
    fills = paths(clean).map { |p| p["fill"] }
    expect(fills).to eq([ nil, nil, nil, nil, nil, "#0000ff", "red" ])
  end
end
