# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-14, SECU-10 (décision Axionyx du 02/12 22h41, intégration avec le lot A) : tout émetteur
# d'un jeton d'arrivée nomme son ORIGINE. Le test lit l'arbre syntaxique (Prism) de app/ et lib/ ; il liste chaque appel
# à QrToken.arrival, et à QrToken.generate pour la finalité :arrival (appel interne de QrToken compris), et échoue si
# l'un n'a pas `origin:` explicite, avec le fichier et la ligne. Un appel dynamique (send, public_send, method) à
# QrToken échapperait à la lecture : il est refusé aussi.
RSpec.describe QrToken do
  # Origine explicite chez chaque émetteur de jeton d'arrivée.
  let(:calls) { QrTokenCallFinder.scan }

  it "trouve les émetteurs connus (le test lit vraiment le code)" do
    places = calls.select { |call| call[:kind] == :arrival }.map { |call| call[:where].split(":").first }
    expect(places).to include("app/mailers/visitor_mailer.rb", "app/services/wallet_pass.rb", "app/services/kiosk_identification.rb",
                              "lib/tasks/seuil_pentest.rake", "app/models/qr_token.rb")
  end

  it "chaque appel QrToken.arrival / generate(:arrival) nomme son origine" do
    missing = calls.select { |call| call[:kind] == :arrival && !call[:origin] }
    expect(missing).to be_empty, lambda {
      "Jeton d'arrivée sans `origin:` explicite (#{QrToken::ORIGINS.join(' | ')}) :\n" +
        missing.map { |call| "  #{call[:where]}  #{call[:source]}" }.join("\n")
    }
  end

  it "aucun appel dynamique à QrToken (send, public_send, method) qui échapperait à cette lecture" do
    dynamic = calls.select { |call| call[:kind] == :dynamic }
    expect(dynamic).to be_empty, -> { "Appel dynamique à QrToken :\n" + dynamic.map { |call| "  #{call[:where]}  #{call[:source]}" }.join("\n") }
  end

  it "aucune vue ERB n'émet de jeton (elle échapperait à la lecture Prism)" do
    erb = QrTokenCallFinder::ROOTS.flat_map { |root| Dir.glob(Rails.root.join(root, "**/*.erb")) }.select { |file| File.read(file).include?("QrToken") }
    expect(erb).to be_empty
  end
end
