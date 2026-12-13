# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-15 (refonte visuelle 27/11, point 21 « rien de technique affiché », constat du robot
# de parcours) : l'aperçu « Voir ce qui changera » d'un modèle appliqué à un type nommait
# les champs par leur clé (« Champ mis à jour : first_name »). Le serveur rend le libellé de chaque champ du modèle dans
# la langue de l'écran ; l'écran l'affiche.
RSpec.describe "Modèle de parcours : champs nommés par leur libellé (ADM-15)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  it "donne le libellé de chaque champ du modèle, dans la langue demandée" do
    source, target = with_tenant(acme) do
      types = VisitorType.install_defaults!
      [ types.find { |t| t.key == "contractor" }, types.find { |t| t.key == "visitor" } ]
    end
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: source.public_id }, as: :json
    labels = response.parsed_body.dig("changes", "labels")
    expect(labels).to be_a(Hash)
    keys = with_tenant(acme) { source.form_fields.map(&:key) }
    expect(labels.keys).to match_array(keys)
    expect(labels["first_name"]).to eq("Prénom")
    expect(labels.values).to all(be_present)
  end

  it "fait afficher le libellé, la clé seulement à défaut" do
    view = Rails.root.join("app/frontend/app/views/admin/VisitorTypeEdit.vue").read
    expect(view).to include("c.labels?.[key] ?? key")
  end
end
