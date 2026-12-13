# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-05 (préférences de notification par utilisateur, délégation à un assistant) : l'hôte choisit
# un assistant de l'entité ; l'assistant reçoit ses avis et voit, prépare et modifie SES visites, rien de plus ; retrait
# immédiat ; chaque changement journalisé.
RSpec.describe "Mes notifications : préférences et assistant (NOT-05)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    map_groups!(globex)
    %w[b.keller d.favre a.martin].each { |login| sign_in(login) && delete("/app/session") } # comptes projetés depuis l'annuaire
    sign_in("g.meier", slug: "globex") && delete("/app/session") # compte de Globex, aucun rôle chez Acme
  end

  def user(login) = User.find_by!(login: login)
  def visit_of(login) = with_tenant(acme) { create(:visit, site: site, host_user: user(login), scheduled_at: 2.days.from_now, created_by: user(login)) }

  def delegate!(to)
    sign_in("b.keller")
    patch "/app/preferences", params: { preferences: { delegate: to } }, as: :json
    delete "/app/session"
  end

  it "montre à l'assistant les visites de l'hôte qui lui délègue, et seulement elles" do
    boss = visit_of("b.keller")
    other = visit_of("a.martin")
    delegate!("d.favre")
    expect(with_tenant(acme) { AuditEvent.find_by!(action: "delegation.granted").after_data }).to eq("delegate" => user("d.favre").public_id)
    sign_in("d.favre")
    get "/app/visits", params: { tab: "upcoming" }, as: :json
    ids = response.parsed_body["visits"].map { |v| v["public_id"] }
    expect(ids).to include(boss.public_id)
    expect(ids).not_to include(other.public_id)
    get "/app/visits/#{other.public_id}", as: :json
    expect(response).to have_http_status(:not_found)
    get "/app/preferences", as: :json
    expect(response.parsed_body.dig("preferences", "delegators").map { |d| d["login"] }).to eq([ "b.keller" ])
    get "/app/registry", params: { site: site.public_id }, as: :json
    expect(response.status).to be_in([ 403, 404 ]) # aucune autre permission
  end

  it "laisse l'assistant préparer une visite pour l'hôte qui lui délègue, jamais pour un autre" do
    delegate!("d.favre")
    sign_in("d.favre")
    get "/app/visits/new", as: :json
    expect(response.parsed_body["delegators"]).to eq([ { "login" => "b.keller", "name" => user("b.keller").name } ])
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    book = lambda do |host, hour|
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, host: host,
                                             scheduled_at: 2.days.from_now.change(hour: hour).strftime("%Y-%m-%d %H:%M") },
                                    visitors: [ { first_name: "Marie", last_name: "Curie" } ] }, as: :json
    end
    book.call("b.keller", 10)
    expect(response).to have_http_status(:created), response.body
    expect(with_tenant(acme) { Visit.order(:id).last.host_user.login }).to eq("b.keller")
    book.call("a.martin", 11)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "envoie l'avis d'arrivée à l'hôte et à son assistant" do
    delegate!("d.favre")
    with_tenant(acme) do
      check_in = create(:check_in, visit: visit_of("b.keller"), site: site)
      ArrivalRecorder.after_arrival!(check_in)
      expect(Notification.where(template: "host_mailer.visitor_arrived").map(&:recipient))
        .to contain_exactly("b.keller@acme.example", "d.favre@acme.example")
    end
  end

  it "retire la délégation : l'assistant perd aussitôt l'accès, journalisé" do
    boss = visit_of("b.keller")
    delegate!("d.favre")
    sign_in("b.keller")
    patch "/app/preferences", params: { preferences: { delegate: "" } }, as: :json
    expect(response.parsed_body.dig("preferences", "delegate")).to be_nil
    delete "/app/session"
    expect(with_tenant(acme) { AuditEvent.where(action: "delegation.revoked").count }).to eq(1)
    sign_in("d.favre")
    get "/app/visits/#{boss.public_id}", as: :json
    expect(response).to have_http_status(:not_found)
  end

  it "refuse comme assistant soi-même, un inconnu, un compte d'une autre entité, et l'abandon de l'e-mail sans autre canal" do
    sign_in("b.keller")
    [ "b.keller", "inconnu", "g.meier" ].each do |login|
      patch "/app/preferences", params: { preferences: { delegate: login } }, as: :json
      expect(response).to have_http_status(:unprocessable_content), login
    end
    patch "/app/preferences", params: { preferences: { email: false } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(with_tenant(acme) { NotificationPreference.where.not(delegate_user_id: nil).count }).to eq(0)
  end

  # G5 du 13/11 (MEDIUM) : User est global ; l'appartenance de l'assistant à l'entité se vérifie à chaque usage.
  it "ne donne plus rien à un assistant qui a quitté l'entité, même actif ailleurs : ni avis, ni visites" do
    boss = visit_of("b.keller")
    delegate!("d.favre")
    assistant = user("d.favre")
    with_tenant(acme) do
      RoleAssignment.where(user_id: assistant.id).delete_all # retiré de l'entité (groupe de l'annuaire ou rôle manuel)
      check_in = create(:check_in, visit: boss, site: site)
      ArrivalRecorder.after_arrival!(check_in)
      expect(Notification.where(template: "host_mailer.visitor_arrived").map(&:recipient)).to eq([ "b.keller@acme.example" ])
      boss.update!(scheduled_at: 3.hours.ago) # fin prévue dépassée
      check_in.update!(arrived_at: 3.hours.ago) # arrivé à l'heure (REC-09 : une arrivée tardive décale la fin prévue)
      OverstayAlert.run!(now: Time.current)
      expect(Notification.where(template: "host_mailer.visitor_overstay").map(&:recipient)).to eq([ "b.keller@acme.example" ])
      expect(NotificationPreference.delegator_ids(assistant)).to eq([])
      expect(AuthContext.new(assistant, acme).delegator_ids).to eq([])
    end
  end

  # Revue NOT-05 du 13/11 (MEDIUM) : symétrique pour l'HÔTE qui a délégué ; parti de l'entité et actif ailleurs, il ne
  # délègue plus : l'assistant ne voit plus ses visites ni ne prépare de visite pour lui. Contre-épreuve avant le départ.
  def leave_acme!(login)
    host = user(login)
    with_tenant(acme) { RoleAssignment.where(user_id: host.id).delete_all } # retiré d'Acme
    with_tenant(globex) { create(:role_assignment, user: host) } # toujours actif chez Globex
    expect(host.reload.active).to be(true)
  end

  def book_for(login)
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, host: login,
                                           scheduled_at: 2.days.from_now.change(hour: 10).strftime("%Y-%m-%d %H:%M") },
                                  visitors: [ { first_name: "Marie", last_name: "Curie" } ] }, as: :json
  end

  it "ne montre plus à l'assistant les visites d'un hôte qui a quitté l'entité, même actif ailleurs" do
    boss = visit_of("b.keller")
    delegate!("d.favre")
    sign_in("d.favre")
    get "/app/visits/#{boss.public_id}", as: :json
    expect(response).to have_http_status(:ok) # contre-épreuve : hôte encore membre
    leave_acme!("b.keller")
    expect(with_tenant(acme) { NotificationPreference.delegator_ids(user("d.favre")) }).to eq([])
    get "/app/preferences", as: :json
    expect(response.parsed_body.dig("preferences", "delegators")).to eq([])
    get "/app/visits/#{boss.public_id}", as: :json
    expect(response).to have_http_status(:not_found)
    get "/app/visits", params: { tab: "upcoming" }, as: :json
    expect(response.parsed_body["visits"].map { |v| v["public_id"] }).not_to include(boss.public_id)
  end

  it "refuse à l'assistant « Visite pour » un hôte qui a quitté l'entité, même actif ailleurs (422)" do
    delegate!("d.favre")
    sign_in("d.favre")
    book_for("b.keller")
    expect(response).to have_http_status(:created), response.body # contre-épreuve : hôte encore membre
    leave_acme!("b.keller")
    get "/app/visits/new", as: :json
    expect(response.parsed_body["delegators"]).to eq([])
    expect { book_for("b.keller") }.not_to(change { with_tenant(acme) { Visit.count } })
    expect(response).to have_http_status(:unprocessable_content)
  end

  # Revue cdc_vague2_notif du 13/11 (LOW) : l'assistant voit aussi les PRÉSENTS de l'hôte qui lui délègue, rien de plus.
  def arrived(login, last_name)
    with_tenant(acme) do
      visit = create(:visit, site: site, host_user: user(login), scheduled_at: 1.hour.ago, status: "arrived", created_by: user(login))
      create(:check_in, visit: visit, site: site, visitor: create(:visitor, first_name: "Marie", last_name: last_name))
    end
  end

  def present_names(login)
    sign_in(login)
    get "/app/presence", params: { site: site.public_id }, as: :json
    names = response.parsed_body["rows"].pluck("visitor")
    delete "/app/session"
    names
  end

  it "montre à l'assistant les présents de l'hôte qui lui délègue, jamais ceux d'un autre hôte, et plus après le retrait" do
    arrived("b.keller", "Curie")
    arrived("a.martin", "Sklodowska")
    expect(present_names("d.favre")).to be_empty # contre-épreuve : sans délégation, rien
    delegate!("d.favre")
    expect(present_names("d.favre")).to eq([ "Marie Curie" ])
    sign_in("b.keller")
    patch "/app/preferences", params: { preferences: { delegate: "" } }, as: :json
    delete "/app/session"
    expect(present_names("d.favre")).to be_empty
  end

  # Revue NOT-05 du 13/11 (LOW) : corps sans « preferences » → 422 ; enregistrement simultané (index unique) → repris.
  it "refuse un corps sans préférences (422) et reprend un enregistrement simultané sur la ligne déjà créée" do
    sign_in("b.keller")
    patch "/app/preferences", params: { other: 1 }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    calls = 0
    allow_any_instance_of(NotificationPreference).to receive(:save!).and_wrap_original do |original, *args| # rubocop:disable RSpec/AnyInstance
      calls += 1
      raise ActiveRecord::RecordNotUnique, "Duplicate entry" if calls == 1 # l'autre requête a créé la ligne entre-temps

      original.call(*args)
    end
    patch "/app/preferences", params: { preferences: { delegate: "d.favre" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(calls).to eq(2)
    expect(with_tenant(acme) { NotificationPreference.sole.delegate_user.login }).to eq("d.favre")
  end

  # Revue NOT-05 du 13/11 (LOW) : une erreur sur les destinataires ne saute que l'avis, jamais les autres effets.
  it "isole le calcul des destinataires de l'avis : la vue des présents est rafraîchie malgré l'erreur, journalisée" do
    allow(NotificationPreference).to receive(:arrival_emails).and_raise(ActiveRecord::ConnectionTimeoutError)
    allow(PresenceChannel).to receive(:changed!)
    with_tenant(acme) do
      check_in = create(:check_in, visit: visit_of("b.keller"), site: site)
      expect { ArrivalRecorder.after_arrival!(check_in) }.not_to raise_error
      expect(PresenceChannel).to have_received(:changed!)
      expect(AuditEvent.find_by!(action: "notification.failed").after_data).to include("template" => "host_mailer.visitor_arrived")
    end
  end

  # G5 Axionyx du 13/11 (MEDIUM, fuite inter-entités) : la délégation ne vaut que dans l'entité où elle est posée. Un
  # délégant aussi hôte chez Globex, sur un accueil commun au registre partagé, n'expose rien de Globex à l'assistant.
  it "ne montre à l'assistant d'Acme aucun visiteur de Globex de son délégant, même sur un accueil commun partagé" do
    hall = create(:site, name: "Hall commun", tenants: [ acme, globex ])
    [ acme, globex ].each { |t| hall.site_tenant_for(t).update!(settings: hall.site_tenant_for(t).site_settings.merge(shared_registry: true).to_h) }
    boss = user("b.keller")
    delegate!("d.favre") # délégation posée chez Acme
    with_tenant(globex) { create(:role_assignment, user: boss) } # hôte aussi chez Globex
    [ [ acme, "Curie" ], [ globex, "Noether" ] ].each do |tenant, last_name|
      with_tenant(tenant) do
        visit = create(:visit, site: hall, host_user: boss, scheduled_at: 1.hour.ago, status: "arrived", created_by: boss)
        create(:check_in, visit: visit, site: hall, visitor: create(:visitor, first_name: "Emmy", last_name: last_name))
      end
    end
    sign_in("d.favre")
    get "/app/presence", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["rows"].pluck("visitor")).to eq([ "Emmy Curie" ])
    expect(response.body).not_to include("Noether")
    with_tenant(globex) do # contre-épreuve : le passage de Globex existe bien, chez le même hôte
      expect(CheckIn.joins(:visit).where(visits: { host_user_id: boss.id }).count).to eq(1)
    end
  end

  # Exigences couvertes : NOT-06, INT-10. Teams se choisit seulement quand il est réglé pour l'entité ; jamais une
  # simulation en production.
  it "laisse choisir Teams quand il est relié, le refuse en production tant qu'il n'est que simulé" do
    sign_in("d.favre")
    get "/app/preferences", as: :json
    expect(response.parsed_body["preferences"]).to include("teams_available" => true, "teams_mode" => "simulated")
    patch "/app/preferences", params: { preferences: { teams: true, email: false } }, as: :json
    expect(response.parsed_body["preferences"]).to include("teams" => true, "email" => false)
    expect(with_tenant(acme) { AuditEvent.where(action: "notification_preference.updated").last.after_data["fields"] }).to include("teams")
    allow(Rails.env).to receive(:production?).and_return(true)
    patch "/app/preferences", params: { preferences: { teams: true } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    patch "/app/preferences", params: { preferences: { teams: false, email: false } }, as: :json
    expect(response).to have_http_status(:unprocessable_content) # au moins un canal
  end

  # Revues sécurité ed7b880 et 1487bf9 (LOW) : l'HÔTE parti de l'entité, même actif ailleurs, ne reçoit plus l'avis
  # d'arrivée, de dépassement ni Teams ; son assistant, encore membre, les reçoit toujours. Contre-épreuve avant le départ.
  it "ne prévient plus un hôte parti de l'entité, même actif ailleurs (arrivée, dépassement, Teams), mais son assistant oui" do
    visit = visit_of("b.keller")
    delegate!("d.favre")
    with_tenant(acme) { NotificationPreference.find_by!(user: user("b.keller")).update!(teams: true) }
    with_tenant(acme) { expect(NotificationPreference.arrival_emails(user("b.keller"))).to include("b.keller@acme.example") }
    leave_acme!("b.keller")
    with_tenant(acme) do
      check_in = create(:check_in, visit: visit, site: site)
      ArrivalRecorder.after_arrival!(check_in)
      expect(Notification.where(template: "host_mailer.visitor_arrived").map(&:recipient)).to eq([ "d.favre@acme.example" ])
      expect(Notification.where(template: "teams.visitor_arrived")).to be_empty
      visit.update!(scheduled_at: 3.hours.ago)
      check_in.update!(arrived_at: 3.hours.ago)
      OverstayAlert.run!(now: Time.current)
      expect(Notification.where(template: "host_mailer.visitor_overstay").map(&:recipient)).to eq([ "d.favre@acme.example" ])
    end
  end
end
