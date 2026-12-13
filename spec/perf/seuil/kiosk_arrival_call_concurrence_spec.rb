# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-01, REC-05, KIO-04, REC-04 (contrôle d'Axionyx du 28/11 21h11, règle 5 : deux onglets de la
# même borne validés en même temps créaient deux FICHES, donc deux passages). Arrivées simultanées d'une personne
# NOUVELLE (aucune fiche avant), hors transaction de test (une connexion par fil, comme des fils Puma), par le vrai
# service de la borne : une fiche, un passage ; les autres refusées (ArrivalRecorder::AlreadyPresent, le message de la
# borne). Cache de requêtes actif dans chaque fil, comme dans une requête (geste de 21h40 sur la pile : la fiche créée
# par l'onglet voisin était ignorée, lue depuis le cache). Étape « hors transaction » de bin/ci (:perf).
RSpec.describe KioskArrival, "#call (concurrence)", :perf do # personne nouvelle
  self.use_transactional_tests = false

  let(:suffix) { SecureRandom.hex(4) }
  let(:tenant) { create(:tenant, name: "Onglets #{suffix}", slug: "onglets-#{suffix}") }
  let(:site) { create(:site, name: "Onglets #{suffix}", tenants: [ tenant ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:delivery) { ActsAsTenant.with_tenant(tenant) { VisitorType.install_defaults!.find { |type| type.key == "delivery" } } }

  before do
    [ site, kiosk, delivery ]
    Seuil::Permissions.install_built_in_roles!
    ActsAsTenant.with_tenant(tenant) do # hôtes de l'annuaire factice (d.favre) rattachés à cette entité
      GroupRoleMapping.find_or_create_by!(group_dn: "cn=Seuil-Hosts,ou=groups,dc=acme,dc=example", role: Role.built_in.find_by!(key: "host"))
    end
  end

  def race(threads, last_name, visitor_type: delivery, signature: {})
    gate = Queue.new
    outcomes = Queue.new
    answers = { "first_name" => "Tina", "last_name" => last_name, "company" => "Onglets SA", "email" => "#{last_name.downcase}@visiteurs.example" }
    workers = Array.new(threads) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ActsAsTenant.with_tenant(tenant) do
            gate.pop
            # Cache de requêtes actif, comme dans une requête Puma (le rapprochement est lu une première fois avant le verrou).
            ActiveRecord::Base.cache do
              described_class.new(site: site, kiosk: kiosk, visitor_type: visitor_type, answers: answers, host_login: "d.favre", signature: signature).call
            end
            outcomes << :created
          rescue ArrivalRecorder::AlreadyPresent
            outcomes << :already_present
          rescue KioskArrival::Invalid => e
            outcomes << "Invalid #{e.errors.keys.sort.join(',')}"
          rescue StandardError => e
            outcomes << e.class.name
          end
        end
      end
    end
    Timeout.timeout(5) { Thread.pass until workers.all? { |worker| worker.status == "sleep" } }
    threads.times { gate << true }
    workers.each(&:join)
    Array.new(threads) { outcomes.pop }
  end

  [ 2, 4 ].each do |threads|
    it "ne crée qu'une fiche et qu'un passage pour #{threads} validations simultanées d'une personne nouvelle, sur 10 tours" do
      10.times do |round|
        name = "Onglets#{threads}x#{round}#{suffix}"
        expect(race(threads, name).tally).to eq(created: 1, already_present: threads - 1)
        ActsAsTenant.with_tenant(tenant) do
          visitors = Visitor.where(name_normalized: Visitor.normalize_name(name, "Tina"))
          expect(visitors.count).to eq(1)
          expect(CheckIn.present.where(visitor_id: visitors.select(:id)).count).to eq(1)
        end
      end
    end
  end

  # Contrôle d'Axionyx du 29/11 01h24 (règle 5) : deux onglets qui SIGNENT le règlement et valident ensemble : un
  # passage et UNE signature (la signature de l'onglet refusé n'est jamais gardée : même transaction que l'arrivée).
  it "ne garde qu'une signature pour 4 validations signées simultanées d'une personne nouvelle, sur 5 tours" do
    visitor_type = ActsAsTenant.with_tenant(tenant) { VisitorType.find_by!(key: "visitor") }
    policy = ActsAsTenant.with_tenant(tenant) { create(:policy, kind: "internal", version: 1, active: true, validity_days: 365) }
    signature = { image: "data:image/png;base64,#{Base64.strict_encode64(signature_png)}", policies: [ { "id" => policy.public_id, "version" => policy.version } ] }
    5.times do |round|
      name = "Signe#{round}#{suffix}"
      expect(race(4, name, visitor_type: visitor_type, signature: signature).tally).to eq(created: 1, already_present: 3)
      ActsAsTenant.with_tenant(tenant) do
        visitor = Visitor.find_by!(name_normalized: Visitor.normalize_name(name, "Tina"))
        expect([ CheckIn.where(visitor: visitor).count, Signature.where(visitor: visitor).count ]).to eq([ 1, 1 ])
      end
    end
  end
end
