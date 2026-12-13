# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-14, VIS-05. Contrôle du 28/11 : le lien « continuer sur mon téléphone » de la
# borne, expiré ou déjà utilisé, montrait « Demandez un nouveau lien à votre hôte » alors qu'il vient de la borne. La
# page de ce lien dit « Rescannez la borne » (FR/DE/EN) ; elle est la même quelle que soit la raison (inconnu, expiré,
# utilisé : rien n'est révélé) ; un lien visiteur ordinaire garde sa page habituelle.
RSpec.describe "Lien de borne expiré : « Rescannez la borne »" do
  it "rend la page de la borne pour un lien de borne inconnu ou expiré" do
    get "/visit/kiosk", params: { token: "inconnu" }
    expect(response).to have_http_status(:gone)
    expect(response.body).to include("Rescannez la borne", "Scannen Sie den Code am Kiosk erneut", "Scan the kiosk code again")
    expect(response.body).not_to include("votre hôte")
  end

  it "garde la page habituelle pour un lien visiteur ordinaire" do
    get "/visit/inconnu"
    expect(response).to have_http_status(:gone)
    expect(response.body).not_to include("Rescannez la borne")
  end
end
