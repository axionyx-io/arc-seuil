# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01, SECU-03 (fusion du lot C) : le renommage de l'entité est
# annoncé aux autres sessions (TenantChannel) AUSSI quand la même requête active la 2FA et ferme la session de
# l'administrateur non enrôlé (retour anticipé vers l'enrôlement) ; sans renommage, aucun signal.
RSpec.describe "Signal de renommage de l'entité et retour anticipé de l'enrôlement (ADM-01, SECU-03)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "annonce le nouveau nom même quand la réponse renvoie vers l'enrôlement" do
    sign_in("b.keller")
    expect do
      patch("/app/admin/tenant", params: { tenant: { name: "Acme Renommée SA", two_factor_required: true } }, as: :json)
    end.to have_broadcasted_to(TenantChannel.stream_name(acme)).with(type: "changed")
    expect(response.parsed_body).to include("enroll_required" => true)
    expect(acme.reload.name).to eq("Acme Renommée SA")
  end

  it "n'envoie aucun signal sans renommage" do
    sign_in("b.keller")
    expect do
      patch("/app/admin/tenant", params: { tenant: { two_factor_required: true } }, as: :json)
    end.not_to have_broadcasted_to(TenantChannel.stream_name(acme))
  end
end
