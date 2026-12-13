# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-04, REC-04, URG-01, DISP-02 (résilience : panne de l'annuaire, leçon Microsoft 365 du 12-13/11/2026)
# Une panne de l'annuaire (LDAP, AD, demain Entra ID) n'empêche jamais d'enregistrer un visiteur sans rendez-vous, au
# kiosque comme à l'accueil : sinon il manquerait sur la liste d'urgence. Repli sur la copie locale synchronisée.
RSpec.describe "Résilience : annuaire en panne", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:delivery) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "delivery" } } } # identité, hôte, récapitulatif
  let(:answers) { { first_name: "Marie", last_name: "Curie", company: "Radium SA" } }

  # Annuaire qui ne répond plus : chaque appel lève Unreachable (panne d'infrastructure, comme l'adaptateur LDAP après
  # son délai ou sur connexion refusée).
  let(:down) do
    Class.new(Seuil::Adapters::Directory::Base) do
      attr_reader :calls

      def initialize = (@calls = 0)
      def authenticate(*) = fail!
      def find_user(*) = fail!
      def search_users(*, **) = fail!
      def healthy? = false

      def fail!
        @calls += 1
        raise Seuil::Adapters::Directory::Base::Unreachable, "annuaire injoignable"
      end
    end.new
  end

  def cut_directory!
    allow(Seuil::Adapters).to receive(:for).and_wrap_original do |original, domain, **options|
      domain.to_sym == :directory ? down : original.call(domain, **options)
    end
  end

  before do
    map_groups!(acme)
    map_groups!(globex)
    # Synchronisation horaire faite avant la panne : la copie locale contient les collaborateurs et leurs rôles.
    CrossTenant::DirectorySync.run(directory: Seuil::Adapters::Directory::Fake.new, force: true, authorized_tenant_ids: :all)
  end

  it "au kiosque : trouve l'hôte dans la copie locale, enregistre l'arrivée, et le visiteur est sur la liste d'urgence" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    cut_directory!
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(response).to have_http_status(:ok)
    hit = response.parsed_body["hosts"].sole
    expect([ hit["name"], hit["department"], response.body.include?("d.favre") ]).to eq([ "David Favre", "Ventes", false ])

    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id, host: hit["id"], answers: answers }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { expect(CheckIn.sole.visit.host_user.login).to eq("d.favre") }

    sign_in_local_admin!
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to include("Marie Curie")
  end

  it "à l'accueil : enregistre un visiteur sans rendez-vous avec un hôte de la copie locale" do
    sign_in("a.martin") # session ouverte avant la panne
    cut_directory!
    post "/app/check_ins", params: { site: hall.public_id, visitor_type: delivery.public_id, answers: answers, host: "d.favre" }, as: :json
    expect(response).to have_http_status(:created)
    get "/app/hosts", params: { q: "fav" }, as: :json
    expect(response.parsed_body.to_s).to include("David Favre")
  end

  it "coupe-circuit : ouvert à 3 pannes en 30 s, puis une seule sonde après 30 s ; la recherche reste servie par la copie" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    cut_directory!
    5.times { post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" } }
    expect([ response.status, response.parsed_body["hosts"].size, down.calls ]).to eq([ 200, 1, 3 ])
    travel_monotonic(31) { 2.times { post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" } } }
    expect(down.calls).to eq(4) # une sonde, échouée : le circuit se rouvre, le second appel ne touche plus l'annuaire
  end

  it "la panne de l'annuaire d'une entité n'ouvre que SON circuit : les autres interrogent toujours le leur" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    cut_directory!
    3.times { post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" } }
    expect(down.calls).to eq(3)
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" }
    expect(down.calls).to eq(3) # Acme : ouvert
    post "/kiosk/hosts", params: { tenant: globex.public_id, q: "mei" }
    expect(down.calls).to eq(4) # Globex : fermé, l'annuaire est interrogé
    expect(response.parsed_body["hosts"].pluck("name")).to eq([ "Gian Meier" ])
  end

  it "connexion : 3 pannes ouvrent le circuit de l'annuaire, la 4e tentative répond aussitôt ; le compte TOTP passe" do
    cut_directory!
    4.times { post "/app/session", params: { session: { login: "a.martin", password: "x" } } }
    expect([ response.status, down.calls ]).to eq([ 422, 3 ])
    reasons = AuditEvent.unscoped.where(action: "session.login_failed").map { |event| event.after_data["reason"] }
    expect(reasons).to eq(%w[directory_unavailable] * 4)
    sign_in_local_admin!
  end

  # Revue sécurité MEDIUM-1 (2a6bf76) : un inconnu ne peut pas ouvrir le circuit.
  it "100 logins géants : refusés sans appel à l'annuaire, circuit fermé, une vraie connexion passe juste après" do
    directory = Seuil::Adapters::Directory::Fake.new
    allow(directory).to receive(:authenticate).and_call_original
    login = Authentication::Login.new(directory: directory)
    results = Array.new(100) { login.call(login: "a" * 100_000, password: "x") }
    expect(results.map(&:reason).uniq).to eq([ :invalid_credentials ])
    expect(directory).not_to have_received(:authenticate)
    expect(Seuil::CircuitBreaker.open?("#{directory.circuit_key}:login")).to be(false)
    post "/app/session", params: { session: { login: "z" * 100_000, password: "x" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(AuditEvent.unscoped.where(action: "session.login_failed").last.actor_label.length).to be <= 128
    sign_in("a.martin")
  end

  it "une entrée refusée par l'annuaire (réponse, pas panne) donne la copie sans jamais ouvrir le circuit" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    refusing = Seuil::Adapters::Directory::Fake.new
    allow(refusing).to receive(:search_users).and_raise(Seuil::Adapters::Directory::Base::Unavailable, "recherche refusée")
    allow(Seuil::Adapters).to receive(:for).and_wrap_original do |original, domain, **options|
      domain.to_sym == :directory ? refusing : original.call(domain, **options)
    end
    10.times { post "/kiosk/hosts", params: { tenant: acme.public_id, q: "fav" } }
    expect(response.parsed_body["hosts"].pluck("name")).to eq([ "David Favre" ])
    expect(refusing).to have_received(:search_users).exactly(10).times
  end

  it "la copie ne donne jamais un hôte d'une autre entité, ni un collaborateur désactivé ou sans groupe d'hôte" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    User.find_by!(login: "a.martin").update!(active: false)
    cut_directory!
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "mei" } # g.meier : Globex
    expect(response.parsed_body["hosts"]).to eq([])
    post "/kiosk/hosts", params: { tenant: acme.public_id, q: "martin" }
    expect(response.parsed_body["hosts"]).to eq([])
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("g.meier", acme), answers: answers }
    expect(response.parsed_body["fields"]).to eq("host" => "Valeur non valable.")
  end

  it "une arrivée en mode dégradé ne retire aucun rôle de l'hôte dans les autres entités" do
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    favre = User.find_by!(login: "d.favre")
    before = RoleAssignment.unscoped.where(user: favre).pluck(:tenant_id, :role_id).sort
    cut_directory!
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: delivery.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: answers }
    expect(response).to have_http_status(:created)
    expect(RoleAssignment.unscoped.where(user: favre).pluck(:tenant_id, :role_id).sort).to eq(before)
  end

  # Compte local de secours (TOTP) : seule connexion possible quand l'annuaire est en panne (SECU-03).
  def sign_in_local_admin!
    admin = create(:user, :local, login: "secours", password: "mot-de-passe-de-secours-123")
    Authentication::Totp.enable!(admin)
    with_tenant(acme) { RoleAssignment.create!(user: admin, role: Role.built_in.find_by!(key: "admin"), source: "manual") }
    post "/app/session", params: { session: { login: "secours", password: "mot-de-passe-de-secours-123" } }
    post "/app/session/verify_otp", params: { code: ROTP::TOTP.new(admin.reload.otp_secret).now }
    expect(response).to have_http_status(:found)
  end

  def travel_monotonic(seconds)
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    allow(Seuil::CircuitBreaker).to receive(:monotonic).and_return(now + seconds)
    yield
  end
end
