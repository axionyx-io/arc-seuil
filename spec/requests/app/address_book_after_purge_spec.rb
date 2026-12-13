# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-02, RGPD-04, VIS-10, ADM-12, SEC-02
# Observation du contrôle qualité du 28/11 : la purge de conservation anonymise un visiteur lié à une signature
# (ajout seul, ADR-0025 A.2) ; le carnet d'adresses et la recherche de contacts montraient encore cette fiche « — »,
# chaque nuit. Elle en sort (visitors.anonymized_at) ; la preuve (signature, registre historique) reste intacte, la liste
# de surveillance et l'effacement à la demande ne changent pas.
RSpec.describe "Carnet d'adresses après la purge (RGPD-02, VIS-10)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }
  let(:host_user) { create(:user, login: "hote.carnet", name: "Hélène Hôte") }
  let(:old_day) { 200.days.ago }

  before { map_groups!(acme) }

  def person(last_name, first_name: "Paula", company: "Société #{last_name}", email: "#{I18n.transliterate(last_name).downcase}@ex.ch")
    with_tenant(acme) do
      create(:visitor, first_name: first_name, last_name: last_name, company: company, email: email)
        .tap { |v| v.update_columns(updated_at: old_day) } # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def signed_visit(visitor, at:)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: at, status: "left", host_user: host_user)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "left")
      check_in = create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: at, left_at: at + 1.hour)
      signature = create(:signature, visitor: visitor, check_in: check_in, policy: Policy.first || create(:policy))
      [ visit, signature ]
    end
  end

  def purge!
    with_tenant(acme) do
      RetentionRule.install_defaults!(acme)
      RetentionRule.find_by!(data_type: "visits").update!(days: 90)
      RetentionPurge.new.run!
    end
  end

  def book(params = {})
    get "/app/visitors", params: params, as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  it "montre la fiche au carnet tant que la purge ne l'a pas anonymisée" do
    signed = person("Ancienne")
    signed_visit(signed, at: old_day)
    sign_in("a.martin")
    expect(book(q: "Ancienne")["visitors"].pluck("public_id")).to eq([ signed.public_id ])
  end

  context "with a signed visitor anonymized by the purge (fiche « — » liée à une signature)" do
    let!(:gone) { person("Ancienne") }
    let!(:signature) { signed_visit(gone, at: old_day).last }
    let!(:kept) { person("王", first_name: nil, company: nil, email: nil) } # écriture non latine : nom normalisé vide

    before do
      signed_visit(kept, at: 2.days.ago)
      sign_in("a.martin") # réception : tout le carnet (visitors.read_all)
      purge!
    end

    it "la marque à l'anonymisation et la retire du carnet ; le visiteur en écriture non latine reste" do
      listed = book
      expect([ listed["visitors"].pluck("public_id"), listed["total"] ]).to eq([ [ kept.public_id ], 1 ])
      with_tenant(acme) do
        anonymized = Visitor.find(gone.id)
        expect([ anonymized.last_name, anonymized.anonymized_at ]).to match([ "—", be_within(1.minute).of(Time.current) ])
        expect(Visitor.find(kept.id).anonymized_at).to be_nil
      end
    end

    it "la retire de la recherche de contacts (nom, « — », hôte) et de la fiche" do
      # « — » ne contient ni lettre ni chiffre : rien, jamais tout le carnet (lot du 11/12, Axionyx 14h49) ; sans saisie,
      # le carnet entier, sans elle.
      expect(book(q: "—")["visitors"]).to be_empty
      expect(book["visitors"].pluck("public_id")).to eq([ kept.public_id ])
      expect(book(q: "Ancienne")["visitors"]).to be_empty
      expect(book(host: "hote.carnet")["visitors"].pluck("public_id")).to eq([ kept.public_id ])
      expect(response.body).not_to include("—")
      get "/app/visitors/#{gone.public_id}", as: :json
      expect(response).to have_http_status(:not_found)
    end

    it "ne la laisse plus choisir comme contact à la création d'une visite" do
      type = with_tenant(acme) { VisitorType.install_defaults!.first }
      post "/app/visits", params: { visit: { site: hall.public_id, visitor_type: type.public_id, scheduled_at: 1.day.from_now.iso8601 },
                                    visitors: [ { public_id: gone.public_id, last_name: "x" } ] }
      expect(response).to have_http_status(:not_found)
    end

    it "garde la preuve : ligne de signature intacte, visite au registre historique sans nom" do
      with_tenant(acme) do
        proof = Signature.find(signature.id)
        expect([ proof.visitor_id, proof.check_in_id, proof.policy_sha256 ]).to eq([ signature.visitor_id, signature.check_in_id, signature.policy_sha256 ])
      end
      get "/app/registry", params: { site: hall.public_id, date: old_day.in_time_zone(hall.zone).to_date.iso8601 }, as: :json
      rows = response.parsed_body["rows"]
      expect(rows.map { |row| row.values_at("visitor", "company", "host") }).to eq([ [ "—", nil, "—" ] ])
    end
  end

  it "garde la date de la première anonymisation quand la purge repasse" do
    gone = person("Ancienne")
    signed_visit(gone, at: old_day)
    purge!
    first = with_tenant(acme) { Visitor.find(gone.id).anonymized_at }
    travel_to(400.days.from_now) { purge! }
    expect(with_tenant(acme) { Visitor.find(gone.id).anonymized_at }).to eq(first)
  end

  it "ne change pas la liste de surveillance : la même personne revenue est toujours contrôlée (SEC-02)" do
    gone = person("Interdite", first_name: "Max", company: "Inconnue SA")
    signed_visit(gone, at: old_day)
    purge!
    with_tenant(acme) do
      entry = create(:watchlist_entry, first_name: "Max", last_name: "Interdite", company: "Inconnue SA")
      back = create(:visitor, first_name: "Max", last_name: "Interdite", company: "Inconnue SA")
      visit = create(:visit, site: hall, scheduled_at: 1.hour.from_now, host_user: host_user)
      create(:visit_visitor, visit: visit, visitor: back)
      alerts = WatchlistCheck.visit!(visit)
      expect(alerts.map { |a| [ a.watchlist_entry_id, a.visitor_id, a.match_kind ] }).to eq([ [ entry.id, back.id, "strict" ] ])
      # La fiche anonymisée ne correspond à rien, comme avant (nom « — », normalisé vide).
      expect(WatchlistCheck.matches(Visitor.find(gone.id))).to eq([])
    end
  end

  it "ne change pas l'effacement à la demande : mêmes comptes, journalisé, fiche gardée anonyme pour la signature (RGPD-04)" do
    marie = person("Effacée", first_name: "Marie")
    _, signature = signed_visit(marie, at: 3.days.ago)
    sign_in("b.keller")
    delete "/app/admin/data_subjects/#{marie.public_id}", params: { confirm: "erase" }, as: :json
    expect(response).to have_http_status(:ok)
    # Comptes relevés AVANT ce correctif : identiques.
    before_fix = { "check_ins_anonymized" => 1, "check_ins_deleted" => 0, "signature_images_erased" => 1, "visitors_anonymized" => 2,
                   "visits_anonymized" => 1, "visits_deleted" => 0 }
    expect(response.parsed_body["counts"]).to eq(before_fix)
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "subject.erased" }
    expect(event.after_data).to eq(before_fix.merge("visitor" => marie.public_id))
    with_tenant(acme) do
      erased = Visitor.find(marie.id)
      expect([ erased.first_name, erased.last_name, erased.email, erased.company ]).to eq([ nil, "—", nil, nil ])
      expect(erased.anonymized_at).to be_present
      expect(Signature.exists?(signature.id)).to be(true)
    end
  end
end
