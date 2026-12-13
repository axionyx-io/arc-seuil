# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-18 P7 et ADM-10 (Journal : qui a fait quoi) ; DECISIONS Axionyx 03/12 06h14 : la version n°1
# figée parce qu'un administrateur enregistre une couleur est à SON nom ; « système » est réservé à la migration ou à une
# tâche sans utilisateur (spec/services/kiosk_publication_publish_initial_spec.rb).
RSpec.describe "Version n°1 de la tablette : auteur au Journal (V2-18, ADM-10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def initial_event = with_tenant(acme) { AuditEvent.where(action: "kiosk_release.published").sole }

  it "couleur de l'entité : l'administrateur qui enregistre" do
    patch "/app/admin/tenant", params: { tenant: { colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(initial_event).to have_attributes(actor_label: "b.keller", actor_type: "User")
    expect(initial_event.after_data).to include("origin" => "initial")
  end

  it "couleur d'un site : l'administrateur qui enregistre" do
    patch "/app/admin/sites/#{site.public_id}", params: { settings: { colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(initial_event).to have_attributes(actor_label: "b.keller", actor_type: "User")
  end
end
