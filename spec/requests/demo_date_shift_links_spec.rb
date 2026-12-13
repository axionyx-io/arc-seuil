# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : VIS-03, VIS-14, NOT-02, NOT-03, KIO-03, SECU-09, INT-03 (décision d'Axionyx du
# 28/11 13h13). Après le recalage du jeu gelé, chaque lien d'un e-mail VISIBLE (non « Remplacé ») d'une visite attendue
# ou sur site ouvre une page VALIDE : liens /visit signés (200, jamais la page « lien expiré » 410), QR d'arrivée
# reconnu par la borne, QR Wi-Fi avec la phrase du jour RÉGÉNÉRÉE. Les e-mails réémis le sont par leur chemin normal
# (invitation, rappel avec QR, accès Wi-Fi), vers la boîte interne seulement : 0 relais SMS, 0 requête réseau. Les liens
# des anciens e-mails, remplacés, ne s'ouvrent plus.
RSpec.describe "Recalage du jeu gelé : liens valables dans les e-mails visibles", type: :request do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:gel) { zone.local(2026, 11, 12, 15, 0) }
  let(:env) { { "SEUIL_SHOWCASE" => "1", "SMTP_HOST" => "mailpit" } }
  let(:qr_payloads) { [] }

  # Instance de DÉMONSTRATION (SEUIL_DEMO_MODE=1), comme le recalage en vrai : DemoMail garde le contenu des e-mails
  # remis et le pass visiteur est simulé (aperçu /visit/wallet/…/preview), deux effets que la spec contrôle.
  before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

  def demo = Tenant.find_by!(slug: "demo")
  def hq = Site.find_by!(public_id: Seuil::Seeds::Showcase.stable_site_id("hq")) # jamais par un nom (noms neutres)

  def deliver_queued!
    %w[WifiCredentialJob NotificationDeliveryJob].each do |class_name|
      SolidQueue::Job.where(class_name: class_name, finished_at: nil).order(:id).each do |job|
        ActiveJob::Base.execute(job.arguments)
        job.update!(finished_at: Time.current)
      end
    end
  end

  # Liens personnels des e-mails ; la page publique de confidentialité (RGPD-03, sans jeton, stable) n'en est pas un.
  def links(mails)
    mails.flat_map { |mail| mail.text_part.decoded.scan(%r{https?://[^\s)>"]+}) }.map { |url| URI(url).request_uri }.uniq
         .reject { |path| path.start_with?("/visit/privacy/") }
  end

  def emergency_check_in
    visitor = Visitor.match_in(Visitor.shared, Seuil::Seeds::Showcase::EMERGENCY_VISITOR.slice(:last_name, :first_name, :email).stringify_keys)
    CheckIn.where(visitor: visitor, left_at: nil).order(:arrived_at).last
  end

  # Le jour du gel, comme à l'écran : une visite pré-annoncée (invitation), son rappel, et l'accès Wi-Fi par e-mail de
  # la visiteuse sur site. Les e-mails partent (jobs exécutés) avec les jetons du jour du gel.
  def freeze!
    travel_to(gel) do
      expect { Seuil::Seeds::Showcase.new.run }.to output(/Démo : 2 entités/).to_stdout
      host = User.find_by!(login: "demo.hote")
      # Comme sur l'instance de démonstration (SEUIL_WIFI_ADAPTER=daily_passphrase) : Démo SA donne la phrase du jour.
      demo.update!(settings: demo.settings.to_h.merge("adapters" => { "wifi" => "daily_passphrase" }))
      with_tenant(demo) do
        booking = VisitBooking.new(actor: host, context: AuthContext.new(host, demo),
                                   attributes: { "site" => hq.public_id, "visitor_type" => VisitorType.find_by!(key: "visitor").public_id,
                                                 "scheduled_at" => "2026-11-12T15:30" },
                                   visitors: [ { "first_name" => "Nadia", "last_name" => "Ajoutée", "email" => "nadia.ajoutee@visiteurs.example" } ]).call
        VisitInvitations.deliver!(booking.visit)
        expect(VisitReminder.remind!(booking.visit.visit_visitors.sole, Time.current, demo)).to be(true)
        expect(GuestWifi.issue!(emergency_check_in).delivery).to eq("email")
      end
      deliver_queued!
      with_tenant(demo) { hq.site_tenant_for(demo).wifi_passphrase }
    end
  end

  # E-mails visibles (non « Remplacé ») des visites attendues ou sur site : tous rendus après le recalage.
  def expect_visible_reissued(r)
    with_tenant(demo) do
      live = Visit.where(status: %w[expected arrived], scheduled_at: r.beginning_of_day..)
      visible = Notification.where(visit: live, channel: "email").where.not(status: "replaced").where("template LIKE 'visitor_mailer.%'")
      expect(visible.distinct.pluck(:template)).to include("visitor_mailer.invitation", "visitor_mailer.reminder", "visitor_mailer.wifi")
      expect(visible.pluck(:status).uniq).to eq([ "sent" ]) # tous rendus après le recalage, jetons neufs
      expect(Notification.where(status: "replaced").distinct.pluck(:template)).to contain_exactly("visitor_mailer.invitation", "visitor_mailer.reminder", "visitor_mailer.wifi")
      # Contenu gardé de l'e-mail (DemoMail) : depuis le retour d'Axionyx du 28/11 19h37 (0f30c177), l'aperçu ne
      # garde JAMAIS l'adresse d'un lien personnel du visiteur ; les liens neufs sont prouvés par expect_links_open.
      if defined?(DemoMail) && Notification.column_names.include?("demo_body")
        bodies = visible.where.not(demo_body: nil).pluck(:demo_body).join("\n")
        expect([ bodies.present?, bodies.include?("/visit/") ]).to eq([ true, false ])
      end
    end
  end

  # Chaque lien d'un e-mail réémis : page attendue (200), jamais la page « lien expiré » (guest/links/expired, 410) ;
  # chaque lien des anciens e-mails, remplacés : 410.
  def expect_links_open(old_links)
    new_links = links(ActionMailer::Base.deliveries)
    expect([ new_links.any? { |path| path.start_with?("/visit/") }, new_links & old_links ]).to eq([ true, [] ])
    new_links.each do |path|
      get path
      expect([ path, response.status, response.body.include?("guest-expired") ]).to eq([ path, 200, false ])
    end
    old_links.select { |path| path.start_with?("/visit/") }.each do |path|
      get path
      expect([ path, response.status ]).to eq([ path, 410 ])
    end
  end

  # QR d'arrivée des e-mails réémis reconnus par la borne du site ; QR Wi-Fi : la phrase du jour neuve, jamais l'ancienne.
  def expect_qr_valid(old_phrase)
    post "/kiosk/activate", params: { code: hq.kiosks.first.issue_activation_code! }
    arrivals = qr_payloads.reject { |payload| payload.start_with?("WIFI:") }.uniq
    expect(arrivals).not_to be_empty
    arrivals.each do |token|
      post "/kiosk/arrivals/lookup", params: { tenant: demo.public_id, token: token }
      expect([ response.status, response.parsed_body["candidates"].present? ]).to eq([ 200, true ]) # « Marie C. » à confirmer (V2-4)
    end
    new_phrase = with_tenant(demo) { hq.site_tenant_for(demo).reload.wifi_passphrase }
    wifi = qr_payloads.select { |payload| payload.start_with?("WIFI:") }
    expect([ new_phrase == old_phrase, wifi.any? { |payload| payload.include?(new_phrase) }, wifi.join.include?(old_phrase) ]).to eq([ false, true, false ])
  end

  it "ouvre une page valable pour chaque lien et chaque QR des e-mails visibles ; les anciens liens ne s'ouvrent plus" do
    old_phrase = freeze!
    old_links = links(ActionMailer::Base.deliveries)
    expect(old_links).to include(a_string_starting_with("/visit/"))
    ActionMailer::Base.deliveries.clear
    allow(QrImage).to receive(:png).and_wrap_original { |original, payload| qr_payloads << payload.to_s && original.call(payload) }

    r = zone.local(2026, 11, 13, 9, 30)
    travel_to(r) do
      relays = SolidQueue::Job.where(class_name: "DemoSmsRelayJob").count
      counts = DemoDateShift.new(from: gel, env: env).call.counts
      expect(counts.values_at("invitations_reissued", "reminders_reissued", "wifi_reissued", "wifi_passphrases_regenerated").map { |n| n.to_i.positive? }).to all(be(true))
      deliver_queued!
      # Boîte interne seulement : aucun relais SMS, aucune requête réseau (arc-notifications, SMTP distant).
      expect(SolidQueue::Job.where(class_name: "DemoSmsRelayJob").count - relays).to eq(0)
      expect(WebMock).not_to have_requested(:any, /.*/)
      expect_visible_reissued(r)
      expect_links_open(old_links)
      expect_qr_valid(old_phrase)
    end
  end
end
