# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, V2-14, V2-18 (décisions Axionyx 03/12 01h08 a et 06h36) : la liste des types de l'accueil
# (quels types, nom dans les 3 langues, ordre) est celle de la version PUBLIÉE ; créer, renommer ou retirer un type ne
# change la tablette qu'à « Publier ». L'arrivée applique la même liste. Les champs du formulaire restent lus en direct.
RSpec.describe "Kiosque : types de l'accueil tirés de la version publiée" do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let(:visitor) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "visitor") } }

  before do
    visitor
    post "/kiosk/activate", params: { code: create(:kiosk, site: site).issue_activation_code! }
  end

  def publish! = KioskPublication.publish!(site_tenant, author: nil)

  def served(headers = {})
    get "/kiosk/state", headers: headers
    response.parsed_body["tenants"].sole["visitor_types"]
  end

  def names = served.pluck("name_i18n").pluck("fr")
  def new_type = with_tenant(acme) { create(:visitor_type, key: "auditor", name_i18n: { "fr" => "Auditeur" }, position: 0) }

  def choose(type)
    post "/kiosk/tasks", params: { tenant: acme.public_id, visitor_type: type.public_id }
    response.status
  end

  def retire!(type)
    with_tenant(acme) { type.retire! }
  end

  it "un type créé est absent, et refusé à l'arrivée, jusqu'à Publier", :frozen_clock do
    publish!
    type = new_type
    expect(names).not_to include("Auditeur")
    expect(choose(type)).to eq(404)
    publish!
    expect(names).to include("Auditeur")
    expect(choose(type)).to eq(200)
  end

  it "un type retiré reste servi jusqu'à Publier, puis disparaît", :frozen_clock do
    publish!
    retire!(visitor)
    expect(names).to include("Visiteur")
    expect(choose(visitor)).to eq(200)
    publish!
    expect(names).not_to include("Visiteur")
    expect(choose(visitor)).to eq(404)
  end

  it "un type renommé ou déplacé garde son ancien nom et son ordre jusqu'à Publier", :frozen_clock do
    publish!
    before = names
    with_tenant(acme) { visitor.update!(name_i18n: { "fr" => "Invité", "de" => "Gast", "en" => "Guest" }, position: 99) }
    expect(names).to eq(before)
    publish!
    expect(names).to eq(before - [ "Visiteur" ] + [ "Invité" ])
  end

  it "les champs du formulaire sont lus en direct", :frozen_clock do
    publish!
    with_tenant(acme) { create(:form_field, visitor_type: visitor, key: "plate", label_i18n: { "fr" => "Plaque" }) }
    expect(served.find { |type| type["public_id"] == visitor.public_id }["fields"].pluck("key")).to include("plate")
  end

  it "sans version publiée, la liste est celle d'aujourd'hui" do
    new_type
    expect(names).to include("Auditeur")
    retire!(visitor)
    expect(names).not_to include("Visiteur")
  end

  # La tablette envoie la version qu'elle affiche avec TOUTES ses requêtes, chargement de la configuration compris.
  it "la tablette qui annonce l'ancienne version reçoit la liste et le parcours de la nouvelle", :frozen_clock do
    old = publish!
    travel 1.second
    with_tenant(acme) { JourneyVersion.draft_for(visitor).save_draft!(Journey::Legacy.document_for(%w[identity host summary], [])) }
    new_type
    publish!
    types = served(KioskPublication::HEADER => old.public_id)
    expect(types.pluck("name_i18n").pluck("fr")).to include("Auditeur")
    expect(types.find { |type| type["public_id"] == visitor.public_id }["flow"]).to eq(%w[identity host summary])
  end

  describe "invitation en cours vers un type retiré" do
    let(:participation) do
      with_tenant(acme) do
        visit = create(:visit, site: site, visitor_type: visitor, scheduled_at: Time.current)
        create(:visit_visitor, visit: visit, visitor: create(:visitor))
      end
    end
    let(:token) { with_tenant(acme) { QrToken.arrival(participation, origin: QrToken::INVITATION) } }

    it "l'arrivée marche après Publier, sur le dernier parcours publié, avec le type joint à la réponse", :frozen_clock, :midday do
      with_tenant(acme) { JourneyVersion.draft_for(visitor).save_draft!(Journey::Legacy.document_for(%w[identity host summary], [])) }
      publish!
      token
      travel 1.second
      retire!(visitor)
      publish!
      post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: token }
      expect(response).to have_http_status(:ok), response.body
      expect(response.parsed_body["type"]).to include("public_id" => visitor.public_id, "flow" => %w[identity host summary])
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
      expect(response).to have_http_status(:created), response.body
    end

    it "un type encore à l'accueil n'est pas joint (la tablette l'a déjà)", :frozen_clock, :midday do
      publish!
      post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: token }
      expect(response.parsed_body).not_to have_key("type")
    end
  end
end
