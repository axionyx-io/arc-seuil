# frozen_string_literal: true

require "rails_helper"

# ADM-12 / RGPD-01 / RGPD-02 : purge de conservation par entité. Supprime ce qui est échu, anonymise ce qui est lié à
# une signature (ajout seul ; image effacée, ADR-0025 B1), ne touche jamais une autre entité ni les données récentes,
# journalise des comptes sans nom.
RSpec.describe RetentionPurge, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ]) }

  def visit_with_check_in(tenant, at:, last_name:, signed: false)
    with_tenant(tenant) do
      visitor = create(:visitor, first_name: "Marie", last_name: last_name, email: "#{I18n.transliterate(last_name).downcase}@ex.ch")
      visit = create(:visit, site: hall, scheduled_at: at, purpose: "Motif #{last_name}", status: "left")
      create(:visit_visitor, visit: visit, visitor: visitor)
      check_in = create(:check_in, visit: visit, visitor: visitor, site: hall, arrived_at: at, left_at: at + 1.hour, answers: { "vehicle" => "VD 1" })
      create(:task, visit: visit, label_i18n: { "fr" => "EPI" })
      create(:signature, visitor: visitor, check_in: check_in, policy: create(:policy)) if signed
      visitor.update_columns(updated_at: at) # rubocop:disable Rails/SkipsModelValidations
      [ visit, visitor, check_in ]
    end
  end

  it "supprime ce qui est échu, anonymise ce qui est signé, garde le récent et l'autre entité, journalise des comptes" do
    old_visit, old_visitor, = visit_with_check_in(acme, at: 400.days.ago, last_name: "Ancien")
    signed_visit, signed_visitor, signed_check_in = visit_with_check_in(acme, at: 500.days.ago, last_name: "Signé", signed: true)
    recent_visit, = visit_with_check_in(acme, at: 10.days.ago, last_name: "Récent")
    globex_visit, = visit_with_check_in(globex, at: 400.days.ago, last_name: "Globex")

    preview = with_tenant(acme) { described_class.new.preview }
    expect(preview).to include("visits_deleted" => 1, "visits_anonymized" => 1, "signatures" => "kept", "audit" => "kept")
    expect(with_tenant(acme) { Visit.count }).to eq(3) # l'aperçu n'écrit rien

    with_tenant(acme) { described_class.new.run! }
    state = with_tenant(acme) do
      { old_visit: Visit.exists?(old_visit.id), old_visitor: Visitor.exists?(old_visitor.id),
        signed_purpose: Visit.find(signed_visit.id).purpose, signed_answers: CheckIn.find(signed_check_in.id).answers,
        signature_kept: Signature.exists?(check_in_id: signed_check_in.id), signed_visitor: Visitor.exists?(signed_visitor.id),
        recent_visit: Visit.exists?(recent_visit.id), old_tasks: Task.where(visit_id: [ old_visit.id, signed_visit.id ]).count }
    end
    expect(state).to eq(old_visit: false, old_visitor: false, signed_purpose: nil, signed_answers: {}, signature_kept: true,
                        signed_visitor: true, recent_visit: true, old_tasks: 0)
    expect(with_tenant(globex) { Visit.exists?(globex_visit.id) }).to be(true)
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "purge.executed" }
    expect(event.after_data).to include("visits_deleted" => 1, "visits_anonymized" => 1)
    expect(event.after.to_s).not_to include("Ancien", "Signé", "Marie")
  end

  it "garde le visiteur d'une visite signée sous forme anonyme (ADR-0025 A.2) et purge les photos échues" do
    _, signed_visitor, signed_check_in = visit_with_check_in(acme, at: 500.days.ago, last_name: "Signé", signed: true)
    with_tenant(acme) do
      described_class.new.run!
      # Sa visite est gardée (liée à la signature), le visiteur aussi, mais anonymisé (audit neutre du 26/11, RGPD-02 :
      # il restait nominatif au registre).
      kept = Visitor.find(signed_visitor.id)
      expect([ kept.first_name, kept.last_name, kept.company, kept.email ]).to eq([ nil, "—", nil, nil ])
      Visitor.find(signed_visitor.id).photo.attach(io: StringIO.new("png"), filename: "p.png", content_type: "image/png")
      ActiveStorage::Attachment.where(record: signed_visitor).update_all(created_at: 40.days.ago) # rubocop:disable Rails/SkipsModelValidations
      described_class.new.run!
      expect(Visitor.find(signed_visitor.id).photo).not_to be_attached
      expect(CheckIn.exists?(signed_check_in.id)).to be(true)
    end
  end

  it "anonymise un visiteur qui a signé par lien (sans passage) quand il n'a plus de visite" do
    visit, visitor, check_in = visit_with_check_in(acme, at: 400.days.ago, last_name: "Lien")
    with_tenant(acme) do
      create(:signature, visitor: visitor, check_in: nil, policy: create(:policy)) # signature à l'avance (VIS-05)
      visitor.update_columns(updated_at: 400.days.ago) # rubocop:disable Rails/SkipsModelValidations
      described_class.new.run!
      expect(Visit.exists?(visit.id)).to be(false)
      expect(CheckIn.exists?(check_in.id)).to be(false)
      anonymized = Visitor.find(visitor.id)
      expect([ anonymized.first_name, anonymized.last_name, anonymized.email ]).to eq([ nil, "—", nil ])
    end
  end

  it "borne les durées par type (ADM-12)" do
    with_tenant(acme) do
      RetentionRule.install_defaults!(acme)
      rule = RetentionRule.find_by!(data_type: "visits")
      expect(rule.update(days: 5)).to be(false)
      expect(rule.update(days: 90)).to be(true)
    end
  end

  # Revues review_int08 et review_8fdfa23 (LOW) : livraisons de webhooks bornées, « queued » orpheline comprise, aperçu juste.
  it "supprime les livraisons de webhooks échues depuis 30 jours, en file orpheline comprise, annoncées par l'aperçu (INT-08)" do
    allow(Resolv).to receive(:getaddresses).and_return([ "203.0.113.10" ])
    make = lambda do |tenant, status, age|
      with_tenant(tenant) do
        endpoint = WebhookEndpoint.first || WebhookEndpoint.create!(url: "https://hooks.example/seuil", secret: "s", events: WebhookEndpoint::EVENTS)
        endpoint.deliveries.create!(event: "visit.created", payload: { "event" => "visit.created" }, status: status).tap { |d| d.update_columns(updated_at: age.ago) } # rubocop:disable Rails/SkipsModelValidations
      end
    end
    old = [ make.call(acme, "delivered", 31.days), make.call(acme, "failed", 40.days), make.call(acme, "queued", 40.days) ]
    kept = [ make.call(acme, "queued", 2.days), make.call(acme, "delivered", 29.days), make.call(globex, "delivered", 40.days) ]
    expect(with_tenant(acme) { described_class.new.preview }).to include("webhook_deliveries" => 3) # l'aperçu annonce ce que la purge fera
    with_tenant(acme) { described_class.new.run! }
    expect(WebhookDelivery.unscoped.where(id: old.map(&:id))).to be_empty
    expect(WebhookDelivery.unscoped.where(id: kept.map(&:id)).count).to eq(3)
    event = CrossTenant::AuditTrail.events_for(acme).reverse.find { |e| e.action == "purge.executed" }
    expect(event.after_data).to include("webhook_deliveries" => 3)
  end

  # G5 Axionyx du 14/11 13h42 (LOW) : les sessions sur téléphone (KIO-14) échues depuis plus d'un jour sont supprimées,
  # annoncées par l'aperçu ; une session récente ou vivante reste, et celle d'un kiosque d'un autre site aussi.
  it "supprime les sessions sur téléphone échues depuis plus d'un jour, annoncées par l'aperçu (KIO-14)", :frozen_clock do
    kiosk = create(:kiosk, site: hall)
    other_site = create(:site, name: "Ailleurs", tenants: [ globex ])
    session = ->(k, at) { KioskRemoteSession.create!(kiosk: k, token_digest: SecureRandom.hex(32), expires_at: at) }
    old = session.call(kiosk, 2.days.ago)
    recent = session.call(kiosk, 2.hours.ago)
    live = session.call(kiosk, 5.minutes.from_now)
    elsewhere = session.call(create(:kiosk, site: other_site), 3.days.ago)
    expect(with_tenant(acme) { described_class.new.preview["kiosk_remote_sessions"] }).to eq(1)
    counts = with_tenant(acme) { described_class.new.run!.counts }
    expect(counts["kiosk_remote_sessions"]).to eq(1)
    expect(KioskRemoteSession.where(id: [ old, recent, live, elsewhere ].map(&:id)).pluck(:id)).to contain_exactly(recent.id, live.id, elsewhere.id)
  end
end
