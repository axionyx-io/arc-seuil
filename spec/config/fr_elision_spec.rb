# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §7.5 (langue). Contrôle d'Axionyx du 28/11 (22h21) : « … de votre dernier e-mail de Acme
# SA » ; en français, « de », « que », « le », « la » s'élident devant une voyelle (« d'Acme », « qu'Acme ») ; un texte
# où un NOM (entité, site, entreprise, personne) suit l'un de ces mots donnerait « de Acme SA », « de Orbite SA »,
# « de Anne Martin ». Garde : aucun message français (serveur et écran) ne place un nom juste après ces mots.
RSpec.describe "Français : pas d'élision manquée devant un nom" do
  let(:not_a_name) do
    %w[count n min max time date percent hour from to until minutes days people safe left missing duration version
       next code ssid rows total sent issued revoked at when weekday day before after period retained active seconds
       week month year interval rule zone label]
  end
  let(:pattern) { /\b(de|que|le|la|jusque|lorsque|puisque) (?:%\{|\{)(\w+)\}/ }

  def strings(node, out = [])
    case node
    when Hash then node.each_value { |v| strings(v, out) }
    when Array then node.each { |v| strings(v, out) }
    when String then out << node
    end
    out
  end

  it "aucun nom après « de », « que », « le », « la » (config/locales/fr.yml, app/frontend/locales/fr.json)" do
    texts = strings(YAML.safe_load_file(Rails.root.join("config/locales/fr.yml"), aliases: true)) +
            strings(JSON.parse(Rails.root.join("app/frontend/locales/fr.json").read))
    offenders = texts.flat_map { |text| text.scan(pattern).reject { |_, var| not_a_name.include?(var) }.map { |word, var| "#{word} {#{var}} : #{text[0, 90]}" } }
    expect(offenders).to eq([])
  end

  it "rend la page « lien remplacé » et le consentement photo sans élision manquée pour « Orbite SA »" do
    I18n.with_locale(:fr) do
      expect(I18n.t("guest.replaced.lead", tenant: "Orbite SA")).to include("envoyé par Orbite SA").and(satisfy { |t| !t.match?(/\b(de|que) O/) })
      expect(I18n.t("kiosk.photo.consent", entity: "Orbite SA", days: 30)).not_to match(/\bque O/)
    end
  end
end
