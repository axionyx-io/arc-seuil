# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-08. Lot après livraison, tp-m3 (revue de code af22df3f, Axionyx 09/12 08:53Z) : la fiche de visite
# annonce le refus du serveur avec la phrase de app/frontend/locales/*.json (app.visits.past_move, après la date), le
# serveur refuse avec celle de config/locales/*.yml (app.visits.past_move). Les deux doivent rester la même phrase, dans
# chaque langue : ce test échoue dès qu'elles divergent.
RSpec.describe "Phrase du refus « déplacée dans le passé » : écran et serveur identiques" do
  %w[fr de en].each do |locale|
    it "même phrase dans le JSON de l'écran et le YAML du serveur (#{locale})" do
      front = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "visits", "past_move")
      server = I18n.t("app.visits.past_move", locale: locale, raise: true)
      # Écran : « <date passée> ({date}) : <phrase du serveur> », première lettre en minuscule après les deux-points.
      phrase = front.split(/\(\{date\}\)\s*:\s*/, 2).last
      expect(phrase).not_to eq(front), "l'écran doit dire la date puis la phrase du serveur"
      expect(phrase.sub(/\A./, &:upcase)).to eq(server)
    end
  end
end
