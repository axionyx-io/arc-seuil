# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : V2-15 (E3 données insérables, E5 rendu identique kiosque / e-mail / page / PDF, P7 assaini et CSP),
# ADR-0030 §2 (rendu par classes, jamais d'attribut style sur les pages).
RSpec.describe RichText::Renderer do # les quatre rendus
  let(:png) do
    # PNG 1×1 réel (réencodé par vips dans l'application ; ici, octets fixes).
    Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
  end
  let(:asset_id) { "0190a3b2-0000-7000-8000-000000000001" }
  let(:assets) { ->(id, _sha) { id == asset_id ? { content_type: "image/png", data: png, cid: "img1@seuil" } : nil } }
  let(:values) { { "visitor.name" => "Camille <Exempla>", "tenant.name" => "Acme SA" } }
  let(:document) do
    RichText::Document.parse({ "type" => "doc", "content" => [
      { "type" => "heading", "attrs" => { "level" => 1, "textAlign" => "center" }, "content" => [ { "type" => "text", "text" => "Bienvenue chez " },
                                                                                                    { "type" => "variable", "attrs" => { "key" => "tenant.name" } } ] },
      { "type" => "paragraph", "attrs" => { "indent" => 1 }, "content" => [
        { "type" => "text", "text" => "Bonjour " }, { "type" => "variable", "attrs" => { "key" => "visitor.name" } },
        { "type" => "text", "text" => ", lisez ", "marks" => [ { "type" => "textStyle", "attrs" => { "color" => "red-700", "size" => "xl" } } ] },
        { "type" => "text", "text" => "ceci", "marks" => [ { "type" => "bold" }, { "type" => "link", "attrs" => { "href" => "https://acme.example/r" } } ] },
        { "type" => "text", "text" => " <script>alert(1)</script>", "marks" => [ { "type" => "highlight", "attrs" => { "color" => "yellow" } } ] }
      ] },
      { "type" => "orderedList", "attrs" => { "start" => 3 }, "content" => [
        { "type" => "listItem", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "casque" } ] } ] }
      ] },
      { "type" => "table", "content" => [
        { "type" => "tableRow", "content" => [ { "type" => "tableHeader", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Zone" } ] } ] },
                                                { "type" => "tableHeader", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "EPI" } ] } ] } ] },
        { "type" => "tableRow", "content" => [ { "type" => "tableCell", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Atelier" } ] } ] },
                                                { "type" => "tableCell", "content" => [ { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Lunettes" } ] } ] } ] }
      ] },
      { "type" => "image", "attrs" => { "asset" => asset_id, "sha256" => Digest::SHA256.hexdigest(png), "alt" => "Plan du site", "width" => 50 } }
    ] }, profile: :long, context: "email.visitor_mailer.invitation")
  end

  describe RichText::HtmlRenderer do
    subject(:html) { described_class.render(document, values: values, assets: assets) }

    it "rend la structure avec des classes seulement, sans aucun attribut style ni balise dangereuse" do
      expect(html).to start_with('<div class="rt">')
      expect(html).to include('<h2 class="rt-h1 rt-al-center">Bienvenue chez <span class="rt-var">Acme SA</span></h2>')
      expect(html).to include('<p class="rt-in-1">')
      expect(html).to include('<span class="rt-c-red-700 rt-s-xl">, lisez </span>')
      expect(html).to include('<a href="https://acme.example/r" rel="noopener noreferrer"><strong>ceci</strong></a>')
      expect(html).to include('<mark class="rt-hl-yellow"> &lt;script&gt;alert(1)&lt;/script&gt;</mark>')
      expect(html).to include('<ol start="3">', "<th>Zone</th>".sub("Zone", "<p>Zone</p>"), '<div class="rt-table">')
    end

    it "inclut l'image en data:, à sa largeur" do
      expect(html).to include('<figure class="rt-img rt-w-50 rt-img-center"><img src="data:image/png;base64,')
      expect(html).to include("Camille &lt;Exempla&gt;")
    end

    it "n'écrit ni attribut style ni balise ou attribut dangereux" do
      expect(html).not_to match(/style=|<script|onerror|javascript:/i)
    end

    it "omet une image dont l'empreinte ne correspond plus (fichier remplacé) en gardant son texte" do
      altered = ->(_id, _sha) { { content_type: "image/png", data: png + "x", cid: "x" } }
      out = described_class.render(document, values: values, assets: altered)
      expect(out).to include('rt-img-missing">Plan du site</figure>')
      expect(out).not_to include("data:image")
    end

    it "écrit une variable sans valeur comme du vide, jamais « {{…}} »" do
      expect(described_class.render(document)).not_to include("{{")
    end

    it "n'utilise que des classes définies dans rich_text.css" do
      css = RichText::Stylesheet.css
      html.scan(/class="([^"]+)"/).flatten.flat_map(&:split).uniq.each do |klass|
        expect(css).to include(".#{klass}").or include(" .#{klass} ") unless klass == "rt"
      end
    end
  end

  describe RichText::EmailRenderer do
    subject(:html) { described_class.render(document, values: values, assets: assets) }

    it "rend des styles en ligne tirés des valeurs fermées, l'image en pièce jointe cid:" do
      expect(html).to include("color:#B91C1C;font-size:20px;")
      expect(html).to include("background-color:#FEF08A;")
      expect(html).to include('src="cid:img1@seuil"')
      expect(html).to include("border-collapse:collapse")
      expect(html).to include("Camille &lt;Exempla&gt;")
      expect(html).not_to match(/<script|data:image|javascript:/i)
    end
  end

  describe RichText::TextRenderer do
    it "rend le texte sans aucun signe de mise en forme" do
      text = described_class.render(document, values: values)
      expect(text).to eq(<<~TXT.chomp)
        Bienvenue chez Acme SA

        Bonjour Camille <Exempla>, lisez ceci (https://acme.example/r) <script>alert(1)</script>

        3. casque

        Zone | EPI
        Atelier | Lunettes

        Plan du site
      TXT
    end
  end

  describe RichText::PrawnRenderer do
    it "rend un PDF lisible qui contient le même texte que la page" do
      pdf = PDF::Reader.new(StringIO.new(described_class.render(document, values: values, assets: assets)))
      text = pdf.pages.map(&:text).join("\n").squeeze(" ")
      [ "Bienvenue chez Acme SA", "Bonjour Camille <Exempla>", "ceci", "casque", "Zone", "EPI", "Atelier", "Lunettes" ].each do |expected|
        expect(text).to include(expected)
      end
      expect(pdf.pages.first.xobjects.values.map { |x| x.hash[:Subtype] }).to include(:Image)
    end

    it "honore le saut de page" do
      doc = RichText::Document.parse({ "type" => "doc", "content" => [
        { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Page 1" } ] }, { "type" => "pageBreak" },
        { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Page 2" } ] }
      ] }, profile: :long)
      expect(PDF::Reader.new(StringIO.new(described_class.render(doc))).page_count).to eq(2)
    end
  end

  it "rend le même texte et la même structure dans les quatre sorties (E5)" do
    page = Nokogiri::HTML5.fragment(RichText::HtmlRenderer.render(document, values: values, assets: assets)).text.squeeze(" ")
    mail = Nokogiri::HTML5.fragment(RichText::EmailRenderer.render(document, values: values, assets: assets)).text.squeeze(" ")
    plain = RichText::TextRenderer.render(document, values: values)
    pdf = PDF::Reader.new(StringIO.new(RichText::PrawnRenderer.render(document, values: values, assets: assets))).pages.map(&:text).join(" ").squeeze(" ")
    words = document.plain_text.gsub(/\{\{[^}]+\}\}/, "").scan(/[[:alpha:]]{3,}/).uniq
    words.each do |word|
      expect([ page, mail, plain, pdf ]).to all(include(word))
    end
  end
end
