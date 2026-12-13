# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : §7.5-g, KIO-02, §10.1-07
# Audit neutre du 26/11 : le back-office suivait le navigateur, le paramètre de langue n'était pas conservé ; connexion,
# activation de la borne et choix d'entité n'offraient aucun choix de langue.
RSpec.describe "Choix de la langue hors application", :roles do
  let(:acme) { create(:tenant, :acme) }

  it "garde la langue choisie d'une page à l'autre, et propose FR, DE et EN sur la connexion" do
    get "/app/session/new", params: { locale: "de" }
    expect(response.body).to include('lang="de"')
    get "/app/session/new"
    expect(response.body).to include('lang="de"')
    expect(response.body).to include("?locale=fr", "?locale=en")
    expect(response.body).to include('data-testid="language-links"')
  end

  it "propose le choix de la langue à l'activation de la borne, sans le garder pour l'API" do
    get "/kiosk/activate", params: { locale: "en" }
    expect(response.body).to include('lang="en"', 'data-testid="language-links"')
    get "/api/v1/sites", params: { locale: "de" }
    get "/app/session/new"
    expect(response.body).to include('lang="en"')
  end
end
