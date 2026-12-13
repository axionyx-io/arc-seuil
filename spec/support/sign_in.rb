# frozen_string_literal: true

# Connexion dans les request specs par le vrai parcours (/app/session) avec l'annuaire factice
# (db/seeds/directory.yml). Les rôles viennent des correspondances groupe → rôle de l'entité.
module SignInHelpers
  FAKE_PASSWORDS = { "acme" => "acme-demo-password", "globex" => "globex-demo-password" }.freeze

  # Pose les correspondances de groupes d'une entité pour les rôles intégrés (idempotent).
  # Les groupes vivent dans un seul annuaire (dc=acme,dc=example) : ou=groups pour Acme SA,
  # ou=groups-globex pour Globex SA (un groupe de sociétés, une forêt).
  def map_groups!(tenant, slug = tenant.slug)
    Seuil::Permissions.install_built_in_roles!
    ou = slug == "acme" ? "ou=groups" : "ou=groups-#{slug}"
    ActsAsTenant.with_tenant(tenant) do
      { "admin" => "Seuil-Admins", "reception" => "Seuil-Reception", "security" => "Seuil-Security", "host" => "Seuil-Hosts" }.each do |key, group|
        GroupRoleMapping.find_or_create_by!(group_dn: "cn=#{group},#{ou},dc=acme,dc=example", role: Role.built_in.find_by!(key: key))
      end
    end
  end

  # Connexion par le formulaire, dans le navigateur (specs système).
  def sign_in_through_ui(login, slug: "acme")
    visit "/app"
    fill_in "Identifiant", with: login
    fill_in "Mot de passe", with: FAKE_PASSWORDS.fetch(slug)
    click_button "Continuer"
  end

  def sign_in(login, slug: "acme")
    post "/app/session", params: { session: { login: login, password: FAKE_PASSWORDS.fetch(slug) } }
    expect(response).to have_http_status(:found)
    User.find_by!(login: login)
  end
end

RSpec.configure do |config|
  config.include SignInHelpers, type: :request
  config.include SignInHelpers, type: :system

  # Les compteurs Rack::Attack (mémoire en test) ne doivent pas fuir d'un exemple à l'autre.
  config.before(:each, type: :request) { Rack::Attack.cache.store.clear }
  config.before(:each, type: :system) { Rack::Attack.cache.store.clear }
end

# Les compteurs Rack::Attack sont rangés par fenêtre de temps : un exemple qui franchit une minute pleine voit
# son compteur repartir à zéro. Les exemples de limitation de débit figent l'horloge (:frozen_clock).
RSpec.configure do |config|
  config.around(:each, :frozen_clock) { |example| freeze_time { example.run } }
  # Exemples liés à « aujourd'hui » dans le fuseau du site (présents du jour, fin de journée, échéances) : exécutés à
  # midi, heure de Zurich. Sinon ils changent de résultat autour de minuit (CI rouge le 23/10 à 22 h et à minuit).
  config.around(:each, :midday) do |example|
    next example.run if example.metadata[:frozen_clock]

    # Midi du LENDEMAIN dès 23 h (Zurich) : le cookie de session (12 h) posé à « midi » du jour expirerait à minuit réel,
    # et le navigateur, qui le juge à sa vraie horloge, le jetterait en cours d'exemple (CI finale eaae95c4 du 28/11,
    # home_next_spec renvoyé à la connexion au passage de minuit).
    now = Time.find_zone("Europe/Zurich").now
    travel_to((now.hour >= 23 ? now + 1.day : now).change(hour: 12)) { example.run }
  end
end
