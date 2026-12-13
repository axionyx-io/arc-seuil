# frozen_string_literal: true

require "rails_helper"
require "ripper"

# Exigences couvertes : V2 point 15 (revue lk-M1 du 08/12, décision d'Axionyx du 08/12 04h34 : la tablette ne quitte
# jamais l'application), KIO-12. Inventaire FERMÉ des v-html de l'application kiosque : chacun nommé avec la clé JSON qui
# le nourrit et la spec qui prouve que cette clé est rendue par RichText::Translations.kiosk_html (aucun <a>). Tout
# nouveau v-html fait échouer cette spec tant qu'il n'est pas ajouté ici avec sa preuve. Côté serveur, le code qui nourrit
# la tablette n'appelle jamais le rendu HTML avec liens.
RSpec.describe "Kiosque : chaque v-html ne reçoit que du HTML kiosk_html (analyse statique)" do
  proof = "spec/requests/rich_texts/kiosk_links_spec.rb"
  policy_proof = "spec/requests/rich_texts/kiosk_policy_links_spec.rb"
  # [fichier, expression] => [clé servie, spec qui la prouve sans <a>] (variables locales : aucune constante de premier
  # niveau, une autre spec en déclarait une du même nom)
  inventory = {
    [ "views/Safety.vue", "store.safety.html" ] => [ "réponse safety (SafetyBriefing html → TextsPart.safety_html)", proof ],
    [ "components/PrivacyNotice.vue", "html" ] => [ "état tenants[].privacy_html (PrivacyNotice.published_html kiosk: true)", proof ],
    [ "components/PrivacyPanel.vue", "html" ] => [ "état tenants[].privacy_html (même source, lib/privacy.ts)", proof ],
    [ "views/Policy.vue", "policy.html" ] => [ "/kiosk/policies policies[].html (Policy#html kiosk: true)", policy_proof ],
    [ "components/KioskFrame.vue", "titleHtml" ] => [ "état theme.texts_html.welcome (TextsPart.site_text_html)", proof ],
    [ "views/Summary.vue", "waitingHtml" ] => [ "arrivée waiting_area_html / état site_texts_html.waiting_area", proof ],
    [ "views/Summary.vue", "instructions.html" ] => [ "arrivée instructions_html / état site_texts_html.instructions", proof ],
    [ "views/Summary.vue", "badge.html" ] => [ "arrivée badge_instructions_html / état site_texts_html.badge_instructions", proof ],
    [ "components/KioskFrame.vue", "blockHtml(block, store.locale)" ] =>
      [ "état appearance.html (bloc « Texte », KioskParts::Appearance → KioskLayoutDocument#text_html, kiosk_html)",
        "spec/requests/app/admin/kiosk_layout_text_block_spec.rb" ],
    [ "views/Summary.vue", "farewellHtml" ] => [ "arrivée farewell_html / état theme.texts_html.farewell", proof ]
  }.freeze
  root = Rails.root.join("app/frontend/kiosk")

  it "inventaire fermé : chaque v-html du kiosque est nommé, avec sa source et sa preuve" do
    found = Dir[root.join("**/*.vue")].sort.flat_map do |file|
      File.read(file).scan(/v-html="([^"]+)"/).flatten.map { |expr| [ Pathname(file).relative_path_from(root).to_s, expr ] }
    end.uniq
    expect(found).to match_array(inventory.keys), "v-html non inventorié ou disparu : #{(found - inventory.keys) + (inventory.keys - found)}"
    inventory.each_value { |(_, proof)| expect(Rails.root.join(proof)).to exist }
  end

  # Lignes de CODE d'un source Ruby : commentaires ET contenu des chaînes effacés par le lexer (Ripper). Un « kiosk: true »
  # écrit dans un commentaire ou dans une chaîne n'exempte jamais une ligne (revues kh-m1 et kh-m4 du 08/12). Ripper compte
  # les colonnes en OCTETS : effacement sur la forme binaire (kh-m3, lettres accentuées avant un commentaire).
  def code_lines(source)
    lines = source.b.lines
    Ripper.lex(source).each do |(row, col), type, token|
      next unless %i[on_comment on_tstring_content].include?(type)

      size = token.b.chomp.bytesize
      lines[row - 1][col, size] = " " * size
    end
    lines.map { |line| line.force_encoding(Encoding::UTF_8) }
  end

  # Message : la ligne D'ORIGINE (revue kh-m5) ; la recherche se fait sur la ligne effacée.
  def linked_offenders(source, label)
    original = source.lines
    code_lines(source).each_with_index.filter_map do |line, i|
      linked = line.match?(/Translations\.html\(|HtmlRenderer\.render\(/) ||
               (line.match?(/\.html\(|published_html\(|privacy_html\(/) && !line.include?("kiosk: true"))
      "#{label}:#{i + 1}: #{original[i].strip}" if linked
    end
  end

  it "garde : un « kiosk: true » en commentaire n'exempte pas la ligne (kh-m1)" do
    source = <<~RUBY
      a = policy.html(shown) # kiosk: true
      b = policy.html(shown, kiosk: true) # liens rendus en texte
      # c = policy.html(shown)
    RUBY
    expect(linked_offenders(source, "exemple")).to eq([ "exemple:1: a = policy.html(shown) # kiosk: true" ]) # ligne d'ORIGINE (kh-m5)
  end

  it "garde : « kiosk: true » dans une chaîne n'exempte pas la ligne (kh-m4)" do
    source = <<~RUBY
      d = policy.html("# kiosk: true")
      f = policy.html(shown, kiosk: true)
    RUBY
    expect(linked_offenders(source, "exemple")).to eq([ 'exemple:1: d = policy.html("# kiosk: true")' ])
  end

  it "garde : 18 « é » avant un commentaire final, colonnes Ripper en octets, aucune IndexError (kh-m3)" do
    source = <<~RUBY
      e = "#{"é" * 18}" ; f = policy.html(shown, kiosk: true) # é
      g = policy.html(shown) # #{"é" * 18} kiosk: true
    RUBY
    expect(linked_offenders(source, "exemple")).to eq([ "exemple:2: g = policy.html(shown) # #{"é" * 18} kiosk: true" ])
  end

  it "serveur : le code qui nourrit la tablette ne rend jamais de HTML riche avec liens" do
    files = Dir[Rails.root.join("app/controllers/kiosk_app/**/*.rb")] +
            %w[app/services/kiosk_configuration.rb app/services/safety_briefing.rb].map { |f| Rails.root.join(f).to_s }
    offenders = files.flat_map { |file| linked_offenders(File.read(file), Pathname(file).relative_path_from(Rails.root).to_s) }
    expect(offenders).to eq([])
  end
end
