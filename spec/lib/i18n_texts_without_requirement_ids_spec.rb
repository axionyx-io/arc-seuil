# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : §7.5-g, §1.4-a (audit neutre du 26/11, langues : « RGPD-01 » laissé dans le texte de l'écran,
# y compris en anglais). Les identifiants internes du cahier des charges et des ADR (RGPD-01, ADR-0025…) n'apparaissent
# dans aucun texte de l'interface ni des e-mails, en aucune langue.
RSpec.describe I18n do # textes de l'interface sans identifiant interne
  let(:pattern) { /\b(?:ADM|KIO|VIS|REC|URG|NOT|SEC|STA|OPT|INT|PERF|SECU|DISP|RGPD|ADR)-\d{2,4}\b/ }

  def leaves(node) = node.is_a?(Hash) ? node.values.flat_map { |v| leaves(v) } : [ node.to_s ]

  it "ne cite aucun identifiant d'exigence ni d'ADR dans les textes FR, DE et EN" do
    %w[fr de en].each do |locale|
      vue = leaves(JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read))
      rails = leaves(YAML.load_file(Rails.root.join("config/locales/#{locale}.yml")))
      expect((vue + rails).grep(pattern)).to eq([]), locale
    end
  end
end
