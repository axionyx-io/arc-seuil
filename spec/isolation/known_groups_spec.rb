# frozen_string_literal: true

require "rails_helper"
require_relative "dataset"

# Exigences couvertes : SECU-04, ADM-09 (décision d'Axionyx du 28/11 12h33, option b) : l'écran
# Rôles propose les groupes de l'annuaire DÉJÀ CONNUS de l'entité (ses correspondances groupe → rôle, les groupes de ses
# attributions) ; jamais un groupe connu seulement d'une autre entité, même sur un annuaire commun aux deux. Aucune route
# nouvelle (la liste vient avec GET /app/admin/roles, déjà déclarée), aucune lecture de l'annuaire.
RSpec.describe "Isolation — groupes connus de l'écran Rôles", :isolation, :roles, type: :request do
  let(:ctx) { IsolationDataset.build(self) }

  it "ne propose à l'administrateur d'Acme aucun groupe connu seulement de Globex (correspondance ni attribution)" do
    ctx
    map_groups!(ctx[:acme])
    map_groups!(ctx[:globex])
    with_tenant(ctx[:globex]) do # groupe propre à Globex, sur l'annuaire commun
      GroupRoleMapping.create!(group_dn: "cn=Globex-Seul-#{ctx[:canary]},ou=groups,dc=acme,dc=example", role: Role.built_in.find_by!(key: "host"))
    end
    sign_in("b.keller")
    get "/app/admin/roles", as: :json
    expect(response).to have_http_status(:ok)
    known = response.parsed_body.fetch("known_groups")
    expect(known).to include("cn=Seuil-Admins,ou=groups,dc=acme,dc=example")
    expect(known.join(" ").downcase).not_to include(ctx[:canary].downcase)
    expect(known.join(" ")).not_to include("groups-globex")
    expect(response.body.downcase).not_to include(ctx[:canary].downcase)
  end
end
