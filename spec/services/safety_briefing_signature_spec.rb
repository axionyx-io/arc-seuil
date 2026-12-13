# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12, V2-14 (contrôle lot 3 × lot 14, Axionyx 02/12 23h34-23h35 ; décision 00h38).
# SafetyBriefing garde la signature du lot 3 (skipped:, site_tenant: facultatifs) et ajoute on_path: facultatif : les
# appels des lots A, 3 et 14 restent tous valables ; sans on_path, la présence de l'étape se lit dans le parcours servi
# (Journey::Published).
RSpec.describe SafetyBriefing do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:visitor_type) do
    with_tenant(acme) do
      create(:visitor_type, flow: %w[identity host form safety summary], safety_frequency: "every",
                            safety_text_i18n: { "fr" => "Casque obligatoire." })
    end
  end

  it "accepte les trois formes d'appel (lot A, lot 3, lot 14)" do
    with_tenant(acme) do
      expect(described_class.due?(visitor_type, nil)).to be(true) # lot A
      expect(described_class.due?(visitor_type, nil, skipped: [], site_tenant: site_tenant)).to be(true) # lot 3
      expect(described_class.due?(visitor_type, nil, on_path: true)).to be(true) # lot 14
      expect(described_class.content?(visitor_type, site_tenant)).to be(true) # lot 3, site_tenant positionnel
      expect(described_class.present(visitor_type, video_url: "/v", site_tenant: site_tenant)).to include(text: "Casque obligatoire.")
    end
  end

  it "on_path faux ou étape sautée (skipped) : non dues" do
    with_tenant(acme) do
      expect(described_class.due?(visitor_type, nil, on_path: false)).to be(false)
      expect(described_class.due?(visitor_type, nil, skipped: [ "safety" ])).to be(false)
    end
  end
end
