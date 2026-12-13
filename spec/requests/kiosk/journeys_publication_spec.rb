# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, V2-14 (E6), V2-18 E1 (ADR-0031, ADR-0032) : la part « journeys » est publiée avec la
# tablette (Journey::Part). Enregistrer un brouillon de parcours ne change rien sur une tablette ; publier lui sert la
# version figée ; un brouillon impossible empêche la publication avec un message par type ; une publication sans
# changement reprend la même version figée.
RSpec.describe "Kiosque : parcours publiés avec la tablette (V2-14 × V2-18)" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "visitor") } }
  let(:shorter) { Journey::Legacy.document_for(%w[identity host summary], []) }

  before do
    visitor_type
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  # Ce que l'accueil affiche, figé avec le parcours.
  def shown = with_tenant(acme) { visitor_type.reload.then { |type| { "position" => type.position, "name_i18n" => type.name_i18n } } }

  def served_journey
    get "/kiosk/state"
    response.parsed_body["tenants"].sole["visitor_types"].find { |type| type["public_id"] == visitor_type.public_id }["journey"]
  end

  def save_draft(document) = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(document) }

  it "est déclarée au socle de publication" do
    expect(KioskPublication.registered?(:journeys)).to be(true)
  end

  it "enregistrer le brouillon ne change rien à la tablette ; publier lui sert la version figée", :frozen_clock do
    KioskPublication.publish!(site_tenant, author: nil)
    before = served_journey
    save_draft(shorter)
    expect(served_journey).to eq(before)

    release = KioskPublication.publish!(site_tenant, author: nil)
    version = with_tenant(acme) { JourneyVersion.latest_frozen_for(visitor_type) }
    expect(version.document).to eq(shorter)
    expect(release.part(:journeys)["types"][visitor_type.public_id]).to eq({ "version" => version.public_id, "sha256" => version.sha256 }.merge(shown))
    expect(served_journey).to eq(shorter)
  end

  it "une publication sans changement reprend la même version figée (aucune version nouvelle)", :frozen_clock do
    first = KioskPublication.publish!(site_tenant, author: nil).part(:journeys)
    expect { KioskPublication.publish!(site_tenant, author: nil) }.not_to(change { with_tenant(acme) { JourneyVersion.frozen_versions.count } })
    expect(KioskRelease.unscoped.order(:number).last.part(:journeys)).to eq(first)
  end

  it "un brouillon impossible empêche la publication, avec le nom du type, et rien n'est figé", :frozen_clock do
    impossible = Journey::Legacy.document_for(%w[identity host summary], []).merge("nodes" => [ { "id" => "start", "kind" => "start" } ])
    with_tenant(acme) do
      draft = JourneyVersion.draft_for(visitor_type)
      draft.update_columns(document: impossible) # un brouillon enregistré par l'API est toujours validé : cas extrême
    end

    expect { KioskPublication.publish!(site_tenant, author: nil) }.to raise_error(KioskPublication::Unpublishable) { |error|
      expect(error.problems[:journeys]).to include(a_string_including(visitor_type.name(:fr)))
    }
    expect(with_tenant(acme) { JourneyVersion.frozen_versions.count }).to eq(0)
    expect(KioskRelease.unscoped.count).to eq(0)
  end
end
