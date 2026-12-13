# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-15 (P7 contenu assaini côté serveur), ADR-0030 §1 (schéma fermé, forme canonique).
RSpec.describe RichText::Document do
  def doc(*blocks) = { "type" => "doc", "content" => blocks }
  def para(*inline, attrs: nil) = { "type" => "paragraph", "content" => inline.presence, "attrs" => attrs }.compact
  def text(value, *marks) = { "type" => "text", "text" => value, "marks" => marks.presence }.compact
  def parse(input, profile: :long, context: nil) = described_class.parse(input, profile: profile, context: context)
  def errors_for(input, **opts)
    parse(input, **opts)
    []
  rescue described_class::Invalid => e
    e.errors
  end

  let(:sha) { "a" * 64 }
  let(:asset) { "0190a3b2-0000-7000-8000-000000000001" }

  it "accepte un document complet du profil long et le rend canonique" do
    input = doc(
      { "type" => "heading", "attrs" => { "level" => 1, "textAlign" => "center" }, "content" => [ text("Règlement") ] },
      para(text("Port du "), text("badge", { "type" => "bold" }), text(" visible."), attrs: { "textAlign" => nil, "indent" => 0 }),
      { "type" => "bulletList", "content" => [ { "type" => "listItem", "content" => [ para(text("casque")) ] } ] },
      { "type" => "table", "content" => [ { "type" => "tableRow", "content" => [
        { "type" => "tableHeader", "attrs" => { "colspan" => 1, "rowspan" => 1, "colwidth" => nil }, "content" => [ para(text("Zone")) ] }
      ] } ] },
      { "type" => "image", "attrs" => { "asset" => asset, "sha256" => sha, "alt" => "Plan", "width" => 50, "align" => "left" } },
      { "type" => "pageBreak" }
    )
    document = parse(input)
    expect(document.to_h["content"][1]).to eq(para(text("Port du "), text("badge", { "type" => "bold" }), text(" visible.")))
    expect(document.to_h.dig("content", 3, "content", 0, "content", 0)).not_to have_key("attrs")
    expect(document.images).to eq([ { "align" => "left", "alt" => "Plan", "asset" => asset, "sha256" => sha, "width" => 50 } ])
    expect(document.plain_text).to include("Règlement", "Port du badge visible.", "casque", "Zone")
  end

  it "donne la même forme canonique (et la même empreinte) à deux saisies équivalentes" do
    a = parse(doc(para(text("Bon"), text("jour", { "type" => "italic" }, { "type" => "bold" }))))
    b = parse(doc(para({ "type" => "text", "text" => "Bon", "marks" => [] },
                       text("jo", { "type" => "bold" }, { "type" => "italic" }), text("ur", { "type" => "bold" }, { "type" => "italic" }))))
    expect(a.to_h).to eq(b.to_h)
    expect(a.sha256).to eq(b.sha256)
  end

  it "accepte les couleurs, polices, tailles et surlignages de la liste fermée, et refuse le reste" do
    ok = parse(doc(para(text("x", { "type" => "textStyle", "attrs" => { "color" => "red-700", "font" => "serif", "size" => "xl" } },
                             { "type" => "highlight", "attrs" => { "color" => "yellow" } }))))
    expect(ok.to_h.dig("content", 0, "content", 0, "marks").map { |m| m["type"] }).to eq(%w[textStyle highlight])
    expect(errors_for(doc(para(text("x", { "type" => "textStyle", "attrs" => { "color" => "#ff0000" } }))))).to include("rich_text.bad_attr:textStyle.color")
    expect(errors_for(doc(para(text("x", { "type" => "textStyle", "attrs" => { "font" => "Comic Sans" } }))))).to include("rich_text.bad_attr:textStyle.font")
    expect(errors_for(doc(para(text("x", { "type" => "highlight", "attrs" => { "color" => "red;background:url(x)" } }))))).to include("rich_text.bad_attr:highlight.color")
  end

  it "refuse les charges hostiles sans rien corriger en silence" do
    hostile = {
      "nœud inconnu" => doc({ "type" => "script", "content" => [ text("alert(1)") ] }),
      "lien javascript" => doc(para(text("x", { "type" => "link", "attrs" => { "href" => "javascript:alert(1)" } }))),
      "lien data" => doc(para(text("x", { "type" => "link", "attrs" => { "href" => "data:text/html,<script>" } }))),
      "lien avec guillemet" => doc(para(text("x", { "type" => "link", "attrs" => { "href" => "https://a.example/\" onmouseover=\"x" } }))),
      "image externe" => doc({ "type" => "image", "attrs" => { "src" => "https://evil.example/x.png" } }),
      "image à empreinte fausse" => doc({ "type" => "image", "attrs" => { "asset" => asset, "sha256" => "zz" } }),
      "attribut style" => doc(para(text("x"), attrs: { "style" => "color:red" }).merge("attrs" => { "textAlign" => "center;color:red" })),
      "marque inconnue" => doc(para(text("x", { "type" => "code" }))),
      "texte non chaîne" => doc(para({ "type" => "text", "text" => { "a" => 1 } })),
      "contenu non liste" => doc({ "type" => "paragraph", "content" => "abc" }),
      "racine qui n'est pas un doc" => { "type" => "paragraph" },
      "JSON invalide" => "{ pas du json",
      "bloc intelligent hors profil" => doc({ "type" => "smartBlock", "attrs" => { "kind" => "visit_details" } })
    }
    hostile.each do |label, input|
      expect(errors_for(input)).not_to be_empty, "#{label} aurait dû être refusé"
    end
  end

  it "borne la taille, la profondeur, le nombre d'images et les tableaux" do
    expect(errors_for("x" * (RichText::Schema.limits.fetch("json_bytes") + 1))).to eq([ "rich_text.too_large" ])
    deep = para(text("x"))
    20.times { deep = { "type" => "blockquote", "content" => [ deep ] } }
    expect(errors_for(doc(deep))).to include("rich_text.too_deep")
    images = Array.new(21) { { "type" => "image", "attrs" => { "asset" => asset, "sha256" => sha } } }
    expect(errors_for(doc(*images))).to include("rich_text.too_many_images")
    wide = { "type" => "table", "content" => [ { "type" => "tableRow", "content" => Array.new(13) { { "type" => "tableCell", "content" => [ para(text("c")) ] } } } ] }
    expect(errors_for(doc(wide))).to include("rich_text.table_too_large")
    expect(errors_for(doc(para(text("x" * 2001))), profile: :short)).to include("rich_text.too_long")
  end

  it "applique le profil : le court refuse titres, listes, tableaux et images" do
    expect(errors_for(doc({ "type" => "heading", "attrs" => { "level" => 1 }, "content" => [ text("T") ] }), profile: :short))
      .to include("rich_text.node_not_allowed:heading")
    expect(errors_for(doc({ "type" => "bulletList", "content" => [] }), profile: :short)).to include("rich_text.node_not_allowed:bulletList")
    expect(parse(doc(para(text("Bienvenue", { "type" => "bold" }))), profile: :short).plain_text).to eq("Bienvenue\n")
  end

  it "n'accepte que les variables du contexte (Qb : un règlement ne prend que les variables fixes)" do
    visitor = doc(para(text("Bonjour "), { "type" => "variable", "attrs" => { "key" => "visitor.name" } }))
    expect(parse(visitor, context: "email.visitor_mailer.invitation").variables).to eq([ "visitor.name" ])
    expect(errors_for(visitor, context: "policy")).to include("rich_text.unknown_variable:visitor.name")
    expect(errors_for(doc(para({ "type" => "variable", "attrs" => { "key" => "user.password" } })))).to include("rich_text.unknown_variable:user.password")
    expect { parse(visitor, context: "nope") }.to raise_error(ArgumentError)
  end

  it "accepte les blocs intelligents connus dans le profil e-mail seulement" do
    block = doc({ "type" => "smartBlock", "attrs" => { "kind" => "arrival_qr" } })
    expect(parse(block, profile: :email).smart_blocks).to eq([ "arrival_qr" ])
    expect(errors_for(doc({ "type" => "smartBlock", "attrs" => { "kind" => "secret" } }), profile: :email)).to include("rich_text.bad_smart_block")
  end

  it "rend un document vide valide, et le dit vide" do
    expect(parse(doc).blank?).to be(true)
    expect(described_class.empty(profile: :short).to_h).to eq(doc(para))
  end

  it "fige le document (aucune modification après validation)" do
    document = parse(doc(para(text("x"))))
    expect { document.to_h["content"] << {} }.to raise_error(FrozenError)
  end
end
