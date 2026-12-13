# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, KIO-07 (refonte visuelle 27/11, point 21, tour du CDC) : à la borne, une recherche sans
# résultat affichait « Personne trouvée. », qui se lit « une personne a été trouvée ». Le message dit maintenant
# clairement qu'AUCUNE personne ne correspond, dans chaque langue. V2-3 : la recherche des présents par nom n'existe
# plus ; l'adresse e-mail sans résultat dit aussi clairement « aucune » (unknown_departure, unknown_appointment).
RSpec.describe "Borne : recherche sans résultat sans ambiguïté (KIO-04, KIO-07)" do
  let(:kiosk) { ->(locale) { JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).fetch("kiosk") } }

  it "dit « Aucune personne trouvée » en français, jamais « Personne trouvée » seul" do
    expect(kiosk.call("fr").fetch("host_none")).to start_with("Aucune personne trouvée")
    expect(kiosk.call("fr").dig("email", "unknown_departure")).to start_with("Aucune arrivée")
    expect(kiosk.call("fr").dig("email", "unknown_appointment")).to start_with("Aucun rendez-vous")
  end

  it "garde un message de négation explicite en allemand et en anglais" do
    expect(kiosk.call("de").fetch("host_none")).to match(/\A(Niemand|Keine)/)
    expect(kiosk.call("en").fetch("host_none")).to match(/\A(Nobody|No one|No match)/)
    expect(%w[unknown_departure unknown_appointment].map { |k| kiosk.call("de").dig("email", k) }).to all(match(/\AHeute kein/))
    expect(%w[unknown_departure unknown_appointment].map { |k| kiosk.call("en").dig("email", k) }).to all(match(/\ANo /))
  end
end
