# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-02, SEC-04, KIO-04, V2-2
# Point 2 de la fiche V2, B1/B2 (plan rév. 4) : la borne n'écrit jamais la fiche ; la liste de surveillance compare donc à
# l'arrivée la FICHE (jeton « déjà venu » présenté, même RETIRÉ) ET ce qui a été DÉCLARÉ (nom tapé, entreprise du
# passage), sur la liste propre et la liste partagée du site ; l'alerte dit sur quoi elle a correspondu (« card » ou
# « declared »). Rien ne change pour la personne à la borne : la réponse est la même avec ou sans correspondance.
RSpec.describe "Kiosque : liste de surveillance au « déjà venu » (point 2, B1/B2)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } }
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch")
    end
  end

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: camille, status: "left")
      create(:check_in, visit: visit, visitor: camille, site: hall, arrived_at: 1.day.ago, left_at: 1.day.ago + 1.hour)
    end
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def token
    post "/kiosk/returning", params: { tenant: acme.public_id, email: camille.email, locale: "fr" }
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: response.parsed_body.dig("candidates", 0, "ref"), locale: "fr" }
    response.parsed_body["token"]
  end

  def walk_in(answers)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       returning: token, answers: answers, locale: "fr" }
    expect(response).to have_http_status(:created)
  end

  def alerts = with_tenant(acme) { WatchlistAlert.where(check_in: CheckIn.order(:id).last).order(:id).to_a }

  it "fiche gardée et nom interdit : UNE alerte « card », même si la déclaration correspond aussi ; fiche intacte" do
    with_tenant(acme) { create(:watchlist_entry, first_name: "Camille", last_name: "Exempla", company: "Globex SA") }
    walk_in(first_name: "Camille", last_name: "Exempla", company: "Globex SA")
    expect(alerts.map { |a| [ a.matched_on, a.match_kind ] }).to eq([ %w[card strict] ])
    expect(with_tenant(acme) { camille.reload.company }).to eq("Exempla Conseil")
  end

  # Revue N7 : après un refus « autre personne », la tablette renvoie AVEC le jeton et new_person : la fiche montrée reste
  # contrôlée et le refus est journalisé une fois ; la saisie est prise telle quelle (valeur retapée acceptée).
  it "autre personne, entreprise obligatoire : 422 puis renvoi avec jeton et new_person → 201, alerte « card », un seul refus journalisé" do
    with_tenant(acme) do
      create(:watchlist_entry, first_name: "Camille", last_name: "Exempla", company: nil)
      visitor_type.form_fields.where(key: "company").update_all(requirement: "required") # rubocop:disable Rails/SkipsModelValidations
    end
    shown = token
    params = { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
               returning: shown, answers: { first_name: "Paul", last_name: "Neutre", company: "Exempla Conseil" }, locale: "fr" }
    post "/kiosk/check_ins", params: params
    expect([ response.status, response.parsed_body["other_person"] ]).to eq([ 422, true ])
    post "/kiosk/check_ins", params: params.merge(new_person: true)
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      check_in = CheckIn.order(:id).last
      expect(check_in.visitor).not_to eq(camille)
      expect(check_in.visitor.company).to eq("Exempla Conseil")
      expect(camille.reload.slice(:first_name, :last_name, :company).values).to eq([ "Camille", "Exempla", "Exempla Conseil" ])
      expect(VisitorCorrection.count).to eq(0)
      expect(AuditEvent.where(action: "kiosk.qr_rejected").map { |event| event.after_data["reason"] }).to eq([ "identity_mismatch" ])
    end
    expect(alerts.map(&:matched_on)).to eq([ "card" ])
  end

  it "new_person sans jeton : ignoré (arrivée ordinaire, aucun refus journalisé)" do
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       new_person: true, answers: { first_name: "Paul", last_name: "Neutre" }, locale: "fr" }
    expect(response).to have_http_status(:created)
    expect(with_tenant(acme) { AuditEvent.where(action: "kiosk.qr_rejected").count }).to eq(0)
  end

  it "jeton RETIRÉ (nom tapé d'une autre personne) : la fiche présentée est contrôlée quand même (« card »)" do
    with_tenant(acme) { create(:watchlist_entry, first_name: "Camille", last_name: "Exempla", company: nil) }
    walk_in(first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch")
    with_tenant(acme) { expect(CheckIn.order(:id).last.visitor).not_to eq(camille) }
    expect(alerts.map(&:matched_on)).to eq([ "card" ])
    expect(alerts.map(&:visitor_id)).to eq([ with_tenant(acme) { CheckIn.order(:id).last.visitor_id } ])
  end

  it "jeton RETIRÉ : le nom TAPÉ est contrôlé aussi (« declared »)" do
    with_tenant(acme) { create(:watchlist_entry, first_name: "Paul", last_name: "Neutre", company: nil) }
    walk_in(first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch")
    expect(alerts.map(&:matched_on)).to eq([ "declared" ])
  end

  it "entreprise déclarée : seule la déclaration distingue deux homonymes (« declared »), une alerte par entrée" do
    with_tenant(acme) { create(:watchlist_entry, first_name: "Camille", last_name: "Exempia", company: "Globex SA") }
    walk_in(first_name: "Camille", last_name: "Exempla", company: "Globex SA")
    # Nom approchant : l'entreprise de la fiche (Exempla Conseil) écarte l'entrée, l'entreprise déclarée la retient.
    expect(alerts.map { |a| [ a.matched_on, a.match_kind ] }).to eq([ %w[declared approximate] ])
  end

  it "liste PARTAGÉE du site : la fiche présentée est contrôlée aussi, jeton retiré" do
    [ acme, globex ].each { |tenant| hall.site_tenant_for(tenant).update_settings!(shared_watchlist: true) }
    with_tenant(globex) { create(:watchlist_entry, first_name: "Camille", last_name: "Exempla", company: nil, kind: "banned") }
    walk_in(first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch")
    expect(alerts.map { |a| [ a.matched_on, a.shared_source_tenant_id ] }).to eq([ [ "card", globex.id ] ])
  end

  it "réponse identique à la borne avec ou sans correspondance (aucun mot de la liste)" do
    walk_in(first_name: "Camille", last_name: "Exempla")
    without = response.parsed_body.except("check_in", "departure_qr").keys.sort
    with_tenant(acme) { CheckIn.where(visitor: camille, left_at: nil).update_all(left_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
    with_tenant(acme) { create(:watchlist_entry, first_name: "Camille", last_name: "Exempla") }
    walk_in(first_name: "Camille", last_name: "Exempla", company: "Autre SA")
    expect(response.parsed_body.except("check_in", "departure_qr").keys.sort).to eq(without)
    expect(response.body).not_to include("watchlist", "Motif fictif")
  end
end
