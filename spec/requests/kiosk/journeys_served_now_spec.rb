# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-14, V2-18 (contrat §3 sha 561d673c, décision Axionyx 03/12 01h28) : Journey::Part.served_now
# est une LECTURE PURE de ce que la tablette sert sans part figée, au format de freeze!, jamais le brouillon ; elle nourrit
# KioskPublication.publish_initial! (bascule n+1 : parts figées + served_now des parts manquantes, sans changement
# visible). Le socle de ce worktree n'a pas encore publish_initial! : la bascule est rejouée par le vrai publish! dont la
# part « journeys » est served_now (au lieu de freeze!).
RSpec.describe "Kiosque : parcours servis à la bascule n+1 (Journey::Part.served_now)" do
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

  def counts = [ JourneyVersion.unscoped.order(:id).pluck(:id, :sha256, :frozen_at, :updated_at, :document), AuditEvent.unscoped.count ]
  def entry(part) = part.dig("types", visitor_type.public_id)
  def legacy = with_tenant(acme) { Journey::Legacy.from(visitor_type) }

  def served
    get "/kiosk/state"
    response.parsed_body["tenants"].sole["visitor_types"].find { |type| type["public_id"] == visitor_type.public_id }.slice("journey", "flow")
  end

  def replayed = with_tenant(acme) { Journey::Published.for(visitor_type, site_tenant: site_tenant).document }

  # Bascule n+1 telle que publish_initial! la fera : la part « journeys » publiée est served_now, rien n'est figé.
  def publish_initial!
    allow(Journey::Part).to receive(:freeze!) { |given| Journey::Part.served_now(given) }
    KioskPublication.publish!(site_tenant, author: nil).tap { RSpec::Mocks.space.proxy_for(Journey::Part).reset }
  end

  it "(a) v1 de la reprise : brouillon modifié, puis bascule n+1 : parcours servi et rejoué INCHANGÉS, brouillon jamais servi" do
    v1 = with_tenant(acme) { JourneyVersion.draft_for(visitor_type).freeze! } # v1 identique au parcours en liste (190214)
    before = served
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(shorter) }
    release = publish_initial!
    expect(entry(release.part(:journeys))).to eq({ "sha256" => v1.sha256, "version" => v1.public_id }.merge(shown))
    expect(served).to eq(before)
    expect(replayed).to eq(legacy)
    expect(served["journey"]).not_to eq(shorter)
  end

  it "(b) served_now n'écrit rien : ni version, ni brouillon réécrit, ni journal (trois appels)" do
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(shorter) }
    before = counts
    3.times { Journey::Part.served_now(site_tenant) }
    expect(counts).to eq(before)
  end

  it "(c) type créé après la reprise, sans version figée : version nil, empreinte du parcours en liste, chemin inchangé" do
    before = served
    rows = counts
    part = Journey::Part.served_now(site_tenant)
    expect(counts).to eq(rows) # lecture pure aussi pour un type jamais figé
    expect(entry(part)).to eq({ "sha256" => JourneyVersion.digest(legacy), "version" => nil }.merge(shown))
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(shorter) }
    publish_initial!
    expect(served).to eq(before)
    expect(replayed).to eq(legacy) # Published.from_release écarte version nil : repli sur Legacy.from
    expect(with_tenant(acme) { JourneyVersion.frozen_versions.where(visitor_type_id: visitor_type.id).count }).to eq(0)
  end
end
