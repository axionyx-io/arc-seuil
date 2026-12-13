# frozen_string_literal: true

require "rails_helper"
require_relative "dataset"
require_relative "checks"

# Points 2 et 8 du plan §6 : portée des requêtes pour chaque modèle scopé, et méta-test prouvant que
# ces vérifications détectent bien une fuite quand la portée est levée.
RSpec.describe "Isolation — portée des requêtes", :isolation do
  let(:ctx) { IsolationDataset.build(self) }

  it "ne laisse voir aucune ligne Globex sous Acme, pour chaque modèle scopé" do
    ctx # construit hors portée
    with_tenant(ctx[:acme]) do
      ctx[:records].each do |model, entry|
        next unless model.respond_to?(:scoped_by_tenant?) # Role : non scopée, isolée par ses requêtes (routes_spec)

        leaks = IsolationChecks.leaks_for(model, entry, ctx[:canary])
        expect(leaks).to eq([]), "#{model.name} : #{leaks.join(" ; ")}"
      end
    end
  end

  it "ne laisse pas traverser une table globale vers une autre entité (site partagé)" do
    ctx
    with_tenant(ctx[:acme]) do
      expect(ctx[:hall].tenants).to contain_exactly(ctx[:acme], ctx[:globex]) # la table de jointure est globale
      api_tokens_via_tenant = ctx[:hall].tenants.flat_map { |t| ApiToken.where(tenant_id: t.id).to_a }
      expect(api_tokens_via_tenant.map(&:tenant_id).uniq).to eq([ ctx[:acme].id ])
    end
  end

  describe "méta-test : les vérifications détectent une fuite quand la portée est levée" do
    it "signale chaque modèle comme fuyant sans tenant courant" do
      ctx
      without_tenant do
        ctx[:records].each do |model, entry|
          leaks = IsolationChecks.leaks_for(model, entry, ctx[:canary])
          expect(leaks).to include("count inclut Globex", "find(id Globex) réussit", "ligne Globex dans all"),
                           "#{model.name} : la vérification ne détecte pas la fuite (#{leaks.inspect})"
          # Le canari textuel n'existe que sur les modèles qui portent un champ lisible.
          expect(leaks).to include("canari Globex dans la sérialisation") if entry.globex.to_json.include?(ctx[:canary])
        end
      end
    end

    it "signale une fuite si l'on se trompe d'entité" do
      ctx
      with_tenant(ctx[:globex]) do
        model, entry = ctx[:records].first
        expect(IsolationChecks.leaks_for(model, entry, ctx[:canary])).not_to be_empty
      end
    end
  end
end
