# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-01 (relance si le colis n'est pas récupéré) : relance du destinataire et de son assistant
# après le délai réglé par site (24 h par défaut, 0 = aucune), au plus 3 fois, jamais pour un colis remis ou rendu, ni
# deux fois pour la même échéance ; e-mail sans référence d'envoi, objet sans nom ; purge des colis clos (règle
# « parcels ») sans toucher aux colis à retirer ni à une autre entité.
RSpec.describe ParcelReminder, :frozen_clock, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:recipient) do
    with_tenant(acme) do
      create(:user, name: "David Favre", email: "d.favre@acme.example").tap do |user|
        create(:role_assignment, tenant: acme, user: user, role: Role.built_in.find_by!(key: "host"), source: "manual")
      end
    end
  end

  def parcel(tenant = acme, **attributes)
    with_tenant(tenant) do
      create(:parcel, **{ site: site, recipient_user: recipient, carrier: "DHL", reference: "JD0146", received_at: Time.current,
                          notified_at: Time.current }.merge(attributes))
    end
  end

  def run(now) = with_tenant(acme) { described_class.run!(now: now) }
  def reminders = with_tenant(acme) { Notification.where(template: "parcel_mailer.parcel_reminder").to_a }

  it "relance toutes les 24 h, une fois par échéance, au plus 3 fois" do
    item = parcel
    expect(run(23.hours.from_now)).to eq(0)
    expect(run(24.hours.from_now)).to eq(1)
    expect(run(24.hours.from_now)).to eq(0) # même échéance : une seule relance
    expect(run(47.hours.from_now)).to eq(0)
    expect([ run(48.hours.from_now), run(72.hours.from_now), run(200.hours.from_now) ]).to eq([ 1, 1, 0 ]) # 3 au plus
    expect(reminders.map(&:recipient)).to eq([ "d.favre@acme.example" ] * 3)
    expect(with_tenant(acme) { item.reload.reminders_count }).to eq(Parcel::MAX_REMINDERS)
    expect(with_tenant(acme) { AuditEvent.where(action: "parcel.reminded").pluck(:after).map { |a| JSON.parse(a)["reminder"] } }).to eq([ 1, 2, 3 ])
  end

  it "rend la relance réservée quand l'envoi échoue et continue la passe pour les colis suivants" do
    failing = parcel
    other = parcel
    allow(ParcelDesk).to receive(:notify!).and_call_original
    allow(ParcelDesk).to receive(:notify!).with(having_attributes(id: failing.id), "parcel_reminder").and_raise(StandardError, "panne")
    expect(run(24.hours.from_now)).to eq(1)
    expect(with_tenant(acme) { [ failing.reload.reminders_count, failing.last_reminded_at, other.reload.reminders_count ] })
      .to eq([ 0, nil, 1 ])
    allow(ParcelDesk).to receive(:notify!).and_call_original
    expect(run(25.hours.from_now)).to eq(1) # la relance rendue repart à la passe suivante
  end

  it "rappelle le colis sans référence ni nom dans l'objet, et ne relance jamais un colis remis" do
    item = parcel
    mail = with_tenant(acme) { ParcelMailer.with(parcel: item).parcel_reminder.message }
    expect(mail.subject).to eq("Rappel\u00A0: un colis vous attend à l'accueil (Acme — siège)")
    expect(mail.text_part.decoded).to include("DHL", "Acme — siège")
    expect(mail.text_part.decoded).not_to include("JD0146")
    with_tenant(acme) { item.update!(status: "collected", closed_at: Time.current) }
    expect(run(30.hours.from_now)).to eq(0)
  end

  it "suit le délai du site, ne relance pas si le site l'a désactivée, et prévient aussi l'assistant" do
    assistant = with_tenant(acme) { create(:user, name: "Zoé Assistante", email: "z.assistante@acme.example") }
    with_tenant(acme) do
      create(:role_assignment, tenant: acme, user: assistant, role: Role.built_in.find_by!(key: "host"), source: "manual")
      NotificationPreference.create!(user: recipient, delegate_user: assistant, delegated_at: Time.current)
    end
    parcel
    site.site_tenant_for(acme).update_settings!("parcel_reminder_hours" => 4)
    expect(run(3.hours.from_now)).to eq(0)
    expect(run(4.hours.from_now)).to eq(1)
    # V2-11 : un seul message, l'assistant en copie (NOT-05, décision E4).
    expect(reminders.map { |n| [ n.recipient, n.cc ] }).to eq([ [ "d.favre@acme.example", [ "z.assistante@acme.example" ] ] ])
    site.site_tenant_for(acme).update_settings!("parcel_reminder_hours" => 0)
    expect(run(100.hours.from_now)).to eq(0)
  end

  it "ne relance plus un destinataire parti de l'entité (ni actif ailleurs ni sans rôle ici)" do
    parcel
    expect(run(24.hours.from_now)).to eq(1)
    expect(reminders.map(&:recipient)).to eq([ "d.favre@acme.example" ])
    with_tenant(acme) { RoleAssignment.where(user: recipient).destroy_all } # parti de l'entité, compte toujours actif
    expect(run(48.hours.from_now)).to eq(1)
    expect(reminders.size).to eq(1) # relance comptée et journalisée, aucun e-mail
    expect(with_tenant(acme) { AuditEvent.where(action: "parcel.reminded").pluck(:after).map { |a| JSON.parse(a)["recipients"] } }).to eq([ 1, 0 ])
  end

  it "ne relance jamais deux fois en parallèle : la relance est réservée sous condition avant l'envoi" do
    item = parcel
    with_tenant(acme) do
      expect(described_class.reserve(item, 25.hours.from_now)).to be(true)
      expect(described_class.reserve(item, 25.hours.from_now)).to be(false) # même compte lu : déjà réservée par l'autre
    end
  end

  it "purge les colis clos depuis 90 jours, et ceux jamais retirés reçus depuis 90 jours, avec leurs images, jamais l'autre entité" do
    old = parcel(status: "collected", closed_at: 91.days.ago, received_at: 92.days.ago)
    with_tenant(acme) { old.signature.attach(io: StringIO.new(signature_png), filename: "signature.png", content_type: "image/png") }
    waiting = parcel(received_at: 60.days.ago) # à retirer depuis 60 jours : gardé ; abandonné (200 jours) : purgé
    abandoned = parcel(received_at: 200.days.ago)
    with_tenant(acme) { abandoned.label_photo.attach(io: StringIO.new(signature_png), filename: "etiquette.png", content_type: "image/png") }
    recent = parcel(status: "returned", closed_at: 10.days.ago)
    other = with_tenant(globex) do
      create(:parcel, site: create(:site, tenants: [ globex ]), status: "collected", closed_at: 200.days.ago)
    end
    expect(with_tenant(acme) { RetentionPurge.new.preview["parcels"] }).to eq(2)
    blobs = ActiveStorage::Blob.count
    with_tenant(acme) { RetentionPurge.new.run! }
    with_tenant(acme) { expect(Parcel.pluck(:id)).to contain_exactly(waiting.id, recent.id) }
    with_tenant(globex) { expect(Parcel.pluck(:id)).to eq([ other.id ]) }
    expect(ActiveStorage::Blob.count).to eq(blobs - 2) # signature du colis remis ET photo de l'étiquette du colis abandonné (G5 11h51)
    expect(with_tenant(acme) { AuditEvent.where(action: "purge.executed").last.after_data }).to include("parcels" => 2)
  end
end
