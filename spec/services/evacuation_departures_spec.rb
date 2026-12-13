# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01 (liste d'urgence : toute personne présente), URG-04 (appel nominal), REC-08 (départ
# automatique), RGPD-04 (effacement). Audit de recette du 16/11 (HAUTE, sécurité des personnes) : le départ automatique
# de 20 h faisait partir les présents PENDANT une évacuation ouverte, avec une heure de départ antérieure à son début ;
# ils disparaissaient de la liste d'urgence et de l'appel. Contre-épreuve : sur c8e377df, ces exemples échouent.
RSpec.describe "Évacuation ouverte : personne ne sort de la liste d'urgence (URG-01)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ], auto_checkout_at: "20:00") }
  let(:context) do
    user = create(:user, login: "a.martin", email: "a.martin@acme.example")
    with_tenant(acme) { RoleAssignment.create!(user: user, role: Role.built_in.find_by!(key: "admin"), source: "manual") }
    AuthContext.new(user, acme)
  end

  before { Seuil::Permissions.install_built_in_roles! }

  def present(tenant, at)
    with_tenant(tenant) do
      visit = create(:visit, site: hall, status: "arrived", scheduled_at: at)
      visitor = create(:visitor)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: at)
    end
  end

  def auto_checkout(now) = travel_to(now) { with_tenant(acme) { AutoCheckout.run!(now: now) } }
  def listed(evacuation)
    CrossTenant::Emergency.roster(hall, context, evacuation: evacuation.reload, journal: false).map(&:check_in_id)
  end
  def start(at) = travel_to(at) { CrossTenant::Emergency.start!(hall, context, drill: true).first }
  def finish(evacuation, at) = travel_to(at) { CrossTenant::Emergency.end!(evacuation, context) }

  it "ne fait partir personne pendant l'évacuation ; à la clôture, le départ est daté de la clôture, liste inchangée" do
    a = present(acme, zone.local(2026, 11, 16, 14, 0))
    b = present(acme, zone.local(2026, 11, 16, 15, 0))
    evacuation = start(zone.local(2026, 11, 16, 20, 2))
    expect(auto_checkout(zone.local(2026, 11, 16, 20, 5))).to eq({})
    expect(auto_checkout(zone.local(2026, 11, 16, 20, 25))).to eq({})
    expect(listed(evacuation)).to contain_exactly(a.public_id, b.public_id)
    with_tenant(acme) { expect([ a.reload.left_at, b.reload.left_at ]).to eq([ nil, nil ]) }
    finish(evacuation, zone.local(2026, 11, 16, 20, 30))
    expect(auto_checkout(zone.local(2026, 11, 16, 20, 35))).to eq(hall => 2)
    with_tenant(acme) { expect([ a.reload.left_at, a.departure_origin ]).to eq([ zone.local(2026, 11, 16, 20, 30), "auto" ]) }
    expect(listed(evacuation)).to contain_exactly(a.public_id, b.public_id) # rapport après évacuation : toujours là
  end

  it "garde l'heure réglée quand l'évacuation s'est terminée avant elle" do
    a = present(acme, zone.local(2026, 11, 16, 14, 0))
    evacuation = start(zone.local(2026, 11, 16, 17, 0))
    finish(evacuation, zone.local(2026, 11, 16, 17, 30))
    expect(auto_checkout(zone.local(2026, 11, 16, 20, 5))).to eq(hall => 1)
    with_tenant(acme) { expect(a.reload.left_at).to eq(zone.local(2026, 11, 16, 20, 0)) }
    expect(listed(evacuation)).to include(a.public_id)
  end

  it "ne date jamais un départ avant le début d'une évacuation ouverte, quel que soit le chemin (ArrivalRecorder)" do
    a = present(acme, zone.local(2026, 11, 16, 14, 0))
    evacuation = start(zone.local(2026, 11, 16, 20, 2))
    travel_to(zone.local(2026, 11, 16, 20, 10)) do
      with_tenant(acme) { ArrivalRecorder.depart!(a.reload, origin: "desk", at: zone.local(2026, 11, 16, 18, 0)) }
    end
    with_tenant(acme) { expect([ a.reload.left_at, a.left_recorded_at ]).to eq([ zone.local(2026, 11, 16, 20, 10), zone.local(2026, 11, 16, 20, 10) ]) }
    expect(listed(evacuation)).to include(a.public_id) # geste humain : reste sur la liste, avec son départ
  end

  it "garde sur la liste une personne dont un départ antérieur a été écrit APRÈS le début (défense en profondeur)" do
    a = present(acme, zone.local(2026, 11, 16, 14, 0))
    gone = present(acme, zone.local(2026, 11, 16, 9, 0))
    with_tenant(acme) { gone.update!(left_at: zone.local(2026, 11, 16, 12, 0), left_recorded_at: zone.local(2026, 11, 16, 12, 0)) }
    evacuation = start(zone.local(2026, 11, 16, 20, 2))
    travel_to(zone.local(2026, 11, 16, 20, 6)) do
      with_tenant(acme) { a.update_columns(left_at: zone.local(2026, 11, 16, 18, 0), left_recorded_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
    end
    expect(listed(evacuation)).to eq([ a.public_id ]) # parti à midi, enregistré à midi : hors liste, à raison
    expect(with_tenant(acme) { CrossTenant::Emergency.listed_subject(evacuation, a.public_id) }).to eq(a) # appel nominal
  end

  it "n'efface pas (RGPD) une personne présente sur un site en évacuation" do
    old = present(acme, zone.local(2026, 11, 16, 9, 0))
    start(zone.local(2026, 11, 16, 20, 2))
    travel_to(zone.local(2026, 11, 16, 20, 10)) do
      with_tenant(acme) { expect { DataSubject.new(old.visitor).erase! }.to raise_error(DataSubject::DuringEvacuation) }
    end
  end

  it "ne purge pas une personne présente sur un site en évacuation ; à la clôture, la purge reprend" do
    old = present(acme, zone.local(2025, 8, 1, 9, 0)) # passage resté ouvert, visite échue (rétention 365 jours)
    evacuation = start(zone.local(2026, 11, 16, 20, 2))
    travel_to(zone.local(2026, 11, 16, 20, 10)) { with_tenant(acme) { RetentionPurge.new.run! } }
    with_tenant(acme) { expect(CheckIn.exists?(old.id)).to be(true) }
    expect(listed(evacuation)).to include(old.public_id)
    finish(evacuation, zone.local(2026, 11, 16, 20, 30))
    travel_to(zone.local(2026, 11, 17, 3, 0)) { with_tenant(acme) { RetentionPurge.new.run! } }
    with_tenant(acme) { expect(CheckIn.exists?(old.id)).to be(false) }
  end
end
