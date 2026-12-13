# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : URG-05 (liste d'urgence imprimable), URG-06 (rapport post-évacuation : nombre exact de non
# pointés). Contrôle de gel n4 de la revue de code (16/11) : en français, rails-i18n range 0 dans « one » ; une forme « one » écrite
# en dur (« 1 personne ») annonçait donc 1 personne sur une liste vide. Toute forme « one » du français porte
# %{count} ou s'accompagne d'une forme « zero ».
RSpec.describe "Pluriels français à zéro" do
  def plural_hashes(node, path = [], found = {})
    return found unless node.is_a?(Hash)
    found[path.join(".")] = node if node.key?(:one) && node.key?(:other)
    node.each { |key, value| plural_hashes(value, path + [ key ], found) }
    found
  end

  it "ne fige aucune forme « one » du français sans %{count} ni forme « zero »" do
    forms = plural_hashes(YAML.load_file(Rails.root.join("config/locales/fr.yml")).deep_symbolize_keys[:fr]) # nos textes, pas ceux des gems
    expect(forms.keys).to include("exports.count", "host_mailer.visitor_arrived.participants", "host_mailer.visitor_arrived.visitors")
    fixed = forms.reject { |_, h| h[:one].to_s.include?("%{count}") || h.key?(:zero) }
    expect(fixed.keys).to eq([])
  end

  it "compte 0 personne (visiteurs compris) et un groupe de 0 personne en français, sans toucher l'allemand ni l'anglais" do
    I18n.with_locale(:fr) do
      expect(I18n.t("exports.count", count: 0)).to eq("0 personne")
      expect(I18n.t("exports.count", count: 1)).to eq("1 personne")
      expect(I18n.t("exports.count", count: 2)).to eq("2 personnes")
      expect(I18n.t("host_mailer.visitor_arrived.participants", count: 0)).to eq("Groupe de 0 personne.")
      expect(I18n.t("host_mailer.visitor_arrived.visitors", count: 0)).to eq("Visite de 0 personne.") # forme inclusive, singulier à zéro gardé
    end
    expect(I18n.t("exports.count", count: 0, locale: :de)).to eq("0 Personen")
    expect(I18n.t("exports.count", count: 0, locale: :en)).to eq("0 people")
  end

  it "imprime « 0 personne » sur une liste d'urgence vide en français, jamais « 1 personne »" do
    site = build(:site, name: "Hall", time_zone: "Europe/Zurich")
    pdf = I18n.with_locale(:fr) do
      RosterPdf.new(title: I18n.t("emergency_pdf.title"), site: site, generated_at: Time.current, headers: %w[Nom], rows: []).render
    end
    text = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join("\n")
    expect(text).to include("0 personne", I18n.t("exports.empty", locale: :fr))
    expect(text).not_to include("1 personne")
  end
end
