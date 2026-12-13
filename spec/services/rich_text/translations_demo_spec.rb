# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (reste : confidentialité, consignes de sécurité, textes du site), P6 « migration sans
# perte » (ordre d'Axionyx du 08/12 03h14 : spec OBLIGATOIRE sur les vrais textes de la démo).
#
# Les textes d'avant ne sont JAMAIS réécrits : ils se convertissent à la lecture (RichText::Translations). Cette spec relit
# CHAQUE texte de la démo (extrait de la base de la démo, lecture seule, le 08/12 : confidentialité des entités, consignes
# de sécurité des types, textes de chaque site, lieu d'attente de chaque entrée ; noms et adresse d'entreprise remplacés,
# règle 7, le reste caractère pour caractère) et exige : texte relu = texte d'avant, en texte (e-mail, ancien lecteur) et
# dans le HTML de la tablette et de la page publique. SEUIL_DEMO_TEXTS=<fichier> rejoue la même preuve sur l'extrait brut.
RSpec.describe RichText::Translations do
  source = ENV["SEUIL_DEMO_TEXTS"].presence || Rails.root.join("spec/fixtures/files/demo_texts_rich.json")
  demo = JSON.parse(File.read(source))

  # [libellé, texte, profil, contexte] pour chaque texte non vide de la démo.
  cases = []
  Array(demo["privacy"]).each_with_index do |texts, i|
    texts.each { |locale, text| cases << [ "confidentialité n°#{i + 1} (#{locale})", text, :long, "privacy" ] }
  end
  Array(demo["safety"]).each_with_index do |texts, i|
    texts.each { |locale, text| cases << [ "consignes de sécurité n°#{i + 1} (#{locale})", text, :long, "safety" ] }
  end
  Array(demo["site_texts"]).each_with_index do |texts, i|
    texts.each do |key, by_locale|
      by_locale.each { |locale, text| cases << [ "site n°#{i + 1}, #{key} (#{locale})", text, :short, "site_text.#{key}" ] }
    end
  end
  Array(demo["entrances"]).flatten.each do |entrance|
    entrance["waiting_area_i18n"].to_h.each do |locale, text|
      cases << [ "entrée #{entrance['key']}, lieu d'attente (#{locale})", text, :short, "site_text.waiting_area" ]
    end
  end
  cases.reject! { |c| c[1].blank? }

  def html_text(html)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    fragment.css("br").each { |br| br.replace("\n") }
    fragment.css("p").map(&:text).join("\n\n")
  end

  it "couvre tous les textes de la démo (aucun oublié)" do
    expect(cases.size).to be >= 60 # 66 dans la démo du 08/12
    expect(cases.map { |c| c[3] }.uniq).to include("privacy", "safety", "site_text.welcome", "site_text.farewell", "site_text.instructions",
                                                   "site_text.badge_instructions", "site_text.waiting_area")
  end

  cases.each do |label, text, profile, context|
    it "#{label} : texte relu = texte d'avant (texte et HTML), sans réécriture ni pastille" do
      document = described_class.document(nil, text, profile: profile, context: context)
      expect(described_class.text(document)).to eq(text)
      expect(html_text(described_class.html(document))).to eq(text)
      expect(document.to_h.to_json).not_to include('"variable"')
    end
  end

  it "texte d'avant avec retours à la ligne, signes Markdown, balises et « {{…}} » : relu à l'identique, rien d'interprété" do
    text = "Ligne 1 *pas italique* _ni ça_\nLigne 2 <b>pas gras</b> & {{tenant.name}} # pas un titre\n\n- pas une liste\n1. ni ça"
    document = described_class.document(nil, text, profile: :long, context: "privacy")
    expect(described_class.text(document, values: { "tenant.name" => "Acme SA" })).to eq(text)
    html = described_class.html(document, values: { "tenant.name" => "Acme SA" })
    expect(html_text(html)).to eq(text)
    expect(html).not_to include("<b>", "<em>", "<li>", "<h")
  end
end
