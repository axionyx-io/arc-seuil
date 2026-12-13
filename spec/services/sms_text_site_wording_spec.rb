# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07, URG-04, NOT-04, NOT-07.
# (relecture du guide du 29/11, p. 67 et 105) : le SMS d'exercice disait « évacuation à Siège —
# Combe-Aubert » et celui d'une vraie évacuation « ÉVACUATION en cours à Siège — … » : une préposition collée à un nom de
# site libre (« à Siège », « in Hauptsitz », « at Head office ») qui ne se lit pas. Le site suit un deux-points, dans les
# trois langues, pour l'exercice comme pour l'évacuation réelle ; l'exercice commence toujours par son mot (EXERCICE,
# ÜBUNG, DRILL), le texte réel ne le contient jamais ; deux segments au plus.
RSpec.describe SmsText do
  let(:site) { build(:site, name: "Siège — Combe-Aubert") }

  {
    fr: { real: "ÉVACUATION en cours : Siège — Combe-Aubert. Quittez", drill: "EXERCICE (pas une alerte réelle). Évacuation : Siège — Combe-Aubert. Quittez",
          avoid: [ "à Siège", "à %{site}" ] },
    de: { real: "EVAKUIERUNG: Siège — Combe-Aubert. Verlassen", drill: "ÜBUNG (kein Ernstfall). Evakuierung: Siège — Combe-Aubert. Verlassen",
          avoid: [ "in Siège" ] },
    en: { real: "EVACUATION in progress: Siège — Combe-Aubert. Leave", drill: "DRILL (not a real alert). Evacuation: Siège — Combe-Aubert. Leave",
          avoid: [ "at Siège" ] }
  }.each do |locale, expected|
    it "SMS d'évacuation en #{locale} : réel et exercice nomment le site après un deux-points, sans préposition" do
      real = described_class.render("sms.evacuation", { site: site }, locale: locale)
      drill = described_class.render("sms.evacuation", { site: site, drill: true }, locale: locale)
      expect(real).to start_with(expected[:real])
      expect(drill).to start_with(expected[:drill])
      expected[:avoid].each { |text| expect(real + drill).not_to include(text) }
      expect([ real.length, drill.length ].max).to be <= Seuil::Adapters::Sms::Base::MAX_LENGTH
    end
  end
end
