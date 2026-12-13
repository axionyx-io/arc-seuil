# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-05, NOT-06 (refonte visuelle 27/11, point 21 « zéro plantage » : constat du robot
# de parcours). Décocher « Par e-mail » quand c'est le seul canal répondait « Ce
# collaborateur ne peut pas être votre assistant », message de la délégation, sans rapport avec la case cochée. Chaque
# refus dit maintenant sa vraie raison.
RSpec.describe "Mes notifications : un message juste pour chaque refus (NOT-05)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    sign_in("d.favre") && delete("/app/session")
    sign_in("b.keller")
  end

  def details = response.parsed_body["details"].join(" ")

  it "refuse l'abandon du dernier canal en le disant, sans parler d'assistant" do
    patch "/app/preferences", params: { preferences: { email: false } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(details).to eq(I18n.t("app.preferences.channel_required"))
    expect(details).not_to include("assistant")
  end

  it "refuse Teams non relié en le disant" do
    allow(Seuil::Adapters).to receive(:deliverable?).and_call_original
    allow(Seuil::Adapters).to receive(:deliverable?).with(:teams, tenant: anything).and_return(false)
    patch "/app/preferences", params: { preferences: { teams: true } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(details).to eq(I18n.t("app.preferences.teams_unavailable"))
  end

  it "garde le message de la délégation pour un assistant refusé" do
    patch "/app/preferences", params: { preferences: { delegate: "inconnu" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(details).to eq(I18n.t("app.preferences.delegate_invalid"))
  end

  it "a les trois messages en FR, DE et EN" do
    %w[fr de en].each do |locale|
      %w[channel_required teams_unavailable delegate_invalid].each do |key|
        expect(I18n.t("app.preferences.#{key}", locale: locale, raise: true)).to be_present
      end
    end
  end
end
