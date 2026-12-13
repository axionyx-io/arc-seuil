# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01, SECU-03 (ordre d'Axionyx du 28/11, lot C) : en mode démonstration, le
# refus d'un nom d'entité disait « Slug n'est pas une entité fictive : le mode démonstration n'admet qu'Acme SA et Globex
# SA », alors que les entités fictives de la démo sont Démo SA et Démo Partenaire SA (Seuil::Demo::FICTITIOUS) et que
# l'exploitant peut déclarer un nom présenté. Le message est porté par le NOM et cite les noms réellement admis, tirés de
# la liste fermée (noms présentés compris), dans les trois langues. La règle d'admission elle-même ne change pas. Les noms
# attendus sont lus dans Seuil::Demo::FICTITIOUS, la même source que la règle : jamais figés ici (renommage à
# l'installation, écrivain K, 28/11).
RSpec.describe "Mode démonstration : refus d'un nom d'entité en clair", :roles do
  around do |example|
    previous = ENV.fetch("SEUIL_DEMO_PRESENTED_AS", nil)
    example.run
  ensure
    previous.nil? ? ENV.delete("SEUIL_DEMO_PRESENTED_AS") : ENV["SEUIL_DEMO_PRESENTED_AS"] = previous
    Seuil::Demo.reset!
  end

  before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

  it "porte le refus sur le nom et cite les noms admis pour cette entité (nom présenté compris), en FR, DE et EN" do
    ENV["SEUIL_DEMO_PRESENTED_AS"] = "demo=Client Exemple SA"
    tenant = build(:tenant, slug: "demo", name: "Autre SA").tap(&:validate)
    expect(tenant.errors.attribute_names).to eq([ :name ])
    names = "#{Seuil::Demo::FICTITIOUS.fetch('demo')}, Client Exemple SA"
    {
      fr: "Nom de l'entité n'est pas admis en mode démonstration (noms admis : #{names})",
      de: "Name der Einheit ist im Demonstrationsmodus nicht zulässig (zulässige Namen: #{names})",
      en: "Entity name is not allowed in demonstration mode (allowed names: #{names})"
    }.each { |locale, message| expect(I18n.with_locale(locale) { tenant.errors.full_messages }).to eq([ message ]) }
  end

  it "pour un identifiant hors de la liste, cite toutes les entités fictives admises de la liste fermée" do
    ENV.delete("SEUIL_DEMO_PRESENTED_AS")
    message = I18n.with_locale(:fr) { build(:tenant, slug: "client-reel", name: "Client réel SA").tap(&:validate).errors.full_messages.sole }
    expect(message).to eq("Nom de l'entité n'est pas admis en mode démonstration (noms admis : #{Seuil::Demo::FICTITIOUS.values.join(', ')})")
    expect(message).not_to start_with("Slug")
  end

  it "PATCH /app/admin/tenant : 422 avec le message en clair, le nom n'est pas changé" do
    ENV.delete("SEUIL_DEMO_PRESENTED_AS")
    acme = create(:tenant, :acme)
    map_groups!(acme)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { name: "Client réel SA" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"]).to eq([ "Nom de l'entité n'est pas admis en mode démonstration (noms admis : #{Seuil::Demo::FICTITIOUS.fetch('acme')})" ])
    expect(acme.reload.name).to eq("Acme SA")
  end
end
