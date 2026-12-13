# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-12, STA-06, SECU-09 (refonte visuelle 27/11, point 21 « rien de technique affiché », tour du
# CDC) : des messages de l'interface renvoyaient l'administrateur à « /up/jobs », « SMTP_* dans .env », « SEUIL_APP_URL »
# ou « Mailpit ». Les textes de l'interface disent quoi faire en phrases ; le détail technique reste dans la
# documentation d'exploitation.
RSpec.describe "Interface sans termes d'exploitation" do
  TERMS = %r{/up/jobs|SMTP_|SEUIL_[A-Z_]+|Mailpit|\.env\b|bin/rails|docker}.freeze # rubocop:disable RSpec/LeakyConstantDeclaration

  def strings(node, path = [], &block)
    case node
    when Hash then node.each { |key, value| strings(value, path + [ key ], &block) }
    when Array then node.each_with_index { |value, index| strings(value, path + [ index ], &block) }
    when String then yield path.join("."), node
    end
  end

  %w[fr de en].each do |locale|
    it "n'affiche aucun terme d'exploitation dans les textes de l'interface (#{locale})" do
      found = []
      strings(JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read)) { |key, text| found << "#{key} : #{text[TERMS]}" if text.match?(TERMS) }
      expect(found).to eq([])
    end
  end
end
