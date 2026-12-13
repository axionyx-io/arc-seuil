# frozen_string_literal: true

require "rails_helper"

# SEC-02 : contrôle discret de la liste de surveillance à la pré-annonce et à l'arrivée ; correspondance stricte ou
# approchante ; alerte aux seuls watchlist.manage (canal sans contenu, e-mail sans nom) ; rien de visible pour le
# visiteur au kiosque (réponse identique avec ou sans correspondance) ; badge automatique retenu pour une personne
# interdite jusqu'à la décision de la sécurité (Q-L3-2) ; Globex jamais alertée pour Acme.
RSpec.describe "Liste de surveillance : contrôle et alertes (SEC-02)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:kiosk) { create(:kiosk, site: hall) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(access_profile: "visiteur") } } }

  before do
    map_groups!(acme)
    map_groups!(globex)
    hall.site_tenant_for(acme).update_settings!(access_control: true)
    with_tenant(acme) do
      create(:watchlist_entry, first_name: "Ivan", last_name: "Interdit", company: "Fraude SA", kind: "banned")
      create(:watchlist_entry, first_name: "Vera", last_name: "Importante", company: nil, kind: "vip")
    end
    with_tenant(globex) { create(:watchlist_entry, first_name: "Marie", last_name: "Curie", kind: "banned") }
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def arrive(first, last, company)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id,
                                       host: TenantDirectory.host_token("d.favre", acme), answers: { first_name: first, last_name: last, company: company } }
  end

  def alerts = with_tenant(acme) { WatchlistAlert.order(:id).to_a }

  it "à l'arrivée au kiosque : réponse identique avec ou sans correspondance, alerte, badge retenu pour un interdit" do
    arrive("Marie", "Curie", "Radium SA") # aucune correspondance chez Acme (Marie Curie n'est que dans la liste de Globex)
    clean = response.parsed_body
    expect(alerts).to be_empty
    arrive("ivan", "INTERDIT", "Fraude SA")
    flagged = response.parsed_body
    expect(flagged.keys).to eq(clean.keys)
    volatile = %w[check_in summary departure_qr] # propres à chaque passage
    expect(flagged.except(*volatile)).to eq(clean.except(*volatile))
    expect(response.body).not_to match(/surveillance|watchlist|interdit|alert/i)
    expect(alerts.map { |a| [ a.trigger, a.match_kind, a.entry_kind ] }).to eq([ %w[arrival strict banned] ])
    with_tenant(acme) do
      flagged_check_in = alerts.sole.check_in
      expect(Badge.where(check_in: flagged_check_in)).to be_empty # retenu
      expect(Badge.where(check_in: CheckIn.where.not(id: flagged_check_in.id))).to exist # l'autre visiteur a son badge
    end
    expect(with_tenant(globex) { WatchlistAlert.count }).to eq(0)
  end

  it "relève une correspondance approchante (faute de frappe), mais pas une entreprise différente" do
    arrive("Ivan", "Interdyt", "Fraude SA")
    expect(alerts.map(&:match_kind)).to eq([ "approximate" ])
    arrive("Ivan", "Interdyt", "Boulangerie du Lac")
    expect(alerts.size).to eq(1)
  end

  it "contrôle à la pré-annonce, en job, et prévient la sécurité par un e-mail sans nom" do
    sign_in("c.rossi") # les rôles d'un compte viennent de sa connexion ou de la synchronisation de l'annuaire
    delete "/app/session"
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: hall.public_id, visitor_type: visitor_type.public_id, scheduled_at: 1.day.from_now.iso8601,
                                           duration_min: 60, host: "d.favre" },
                                  visitors: [ { first_name: "Vera", last_name: "Importante", email: "vera@exemple.ch" } ] }, as: :json
    expect(response).to have_http_status(:created)
    expect(response.body).not_to match(/surveillance|watchlist|alert/i)
    job = SolidQueue::Job.where(class_name: "WatchlistCheckJob").last
    with_tenant(acme) { WatchlistCheckJob.perform_now(*ActiveJob::Arguments.deserialize(job.arguments["arguments"])) }
    expect(alerts.map { |a| [ a.trigger, a.entry_kind ] }).to eq([ %w[visit vip] ])
    notify = SolidQueue::Job.where(class_name: "WatchlistNotifyJob").last
    with_tenant(acme) { WatchlistNotifyJob.perform_now(*ActiveJob::Arguments.deserialize(notify.arguments["arguments"])) }
    mails = with_tenant(acme) { Notification.where(template: "security_mailer.watchlist_alert").to_a }
    expect(mails.map(&:recipient)).to include(User.find_by!(login: "c.rossi").email)
  end

  it "laisse la sécurité lire, lever (badge libéré) ou confirmer une alerte ; 404 pour la réception ; tout est journalisé" do
    arrive("Ivan", "Interdit", "Fraude SA")
    alert = alerts.sole
    sign_in("a.martin")
    get "/app/watchlist_alerts", as: :json
    expect(response).to have_http_status(:not_found)
    delete "/app/session"
    sign_in("c.rossi")
    get "/app/watchlist_alerts", as: :json
    expect(response.parsed_body).to include("open" => 1)
    expect(response.parsed_body["alerts"].sole).to include("kind" => "banned", "state" => "open", "visitor" => include("name" => "Ivan Interdit"))
    post "/app/watchlist_alerts/#{alert.public_id}/clear", as: :json
    expect(response.parsed_body.dig("alert", "state")).to eq("cleared")
    expect(with_tenant(acme) { Badge.where(check_in: alert.check_in) }).to exist # badge libéré
    post "/app/watchlist_alerts/#{alert.public_id}/confirm", as: :json
    expect(response).to have_http_status(:conflict)
    actions = CrossTenant::AuditTrail.events_for(acme).map(&:action)
    expect(actions).to include("watchlist_alert.raised", "watchlist_alert.read", "watchlist_alert.cleared")
    texts = CrossTenant::AuditTrail.events_for(acme).map { |e| [ e.before, e.after ].compact.join }.join
    expect(texts).not_to include("Interdit", "Ivan", "Fraude")
  end

  it "signale chaque nouvelle alerte sur le canal de l'entité, sans contenu, depuis un job", type: :channel do
    arrive("Ivan", "Interdit", "Fraude SA")
    job = SolidQueue::Job.where(class_name: "WatchlistNotifyJob").last
    expect { with_tenant(acme) { WatchlistNotifyJob.perform_now(*ActiveJob::Arguments.deserialize(job.arguments["arguments"])) } }
      .to have_broadcasted_to(WatchlistChannel.stream_name(acme)).with(type: "changed")
  end

  it "retient le badge automatique si le contrôle lui-même échoue (échec fermé, G5 PC1)" do
    allow(WatchlistCheck).to receive(:arrival!).and_raise(ActiveRecord::ConnectionTimeoutError)
    arrive("Marie", "Curie", "Radium SA")
    expect(response).to have_http_status(:created) # l'arrivée est enregistrée
    expect(with_tenant(acme) { Badge.count }).to eq(0)
  end
end
