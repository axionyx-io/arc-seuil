# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-11, VIS-15 (invitation à la boîte dédiée → proposition de visite que l'hôte confirme ;
# organisateur = expéditeur et hôte connu, sinon rejet sans réponse ; modification et annulation suivies par l'UID ;
# boîte relevée en job, chaque message rangé).
RSpec.describe InboundInvitations, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:mailbox) { "visites@acme.example" }

  let!(:host) do
    globex
    with_tenant(acme) do
      create(:user, login: "d.favre", name: "David Favre", email: "d.favre@acme.example").tap { |u| create(:role_assignment, user: u) } # hôte
    end
  end

  before { trust_authserv! }

  def ingest(raw) = described_class.ingest!(raw, mailbox_address: mailbox)
  def proposals = with_tenant(acme) { InboundInvitation.order(:id).to_a }

  it "crée une proposition chez l'entité de l'organisateur, avec les seuls participants externes, une fois par message" do
    create(:user, login: "a.martin", email: "a.martin@acme.example") # collègue invité : pas un visiteur
    raw = outlook_invitation(attendees: [ [ "Marie Curie", "marie@radium.example" ], [ "Anne Martin", "a.martin@acme.example" ] ])
    invitation = ingest(raw)
    expect(invitation).to be_a(InboundInvitation)
    expect(invitation).to have_attributes(kind: "request", status: "pending", host_user: host,
                                          starts_at: Time.utc(2026, 11, 20, 9), duration_min: 90, sender_authenticated: true)
    expect(invitation.attendees).to eq([ { "name" => "Marie Curie", "email" => "marie@radium.example" } ])
    expect(ingest(raw)).to eq(:duplicate)
    expect(with_tenant(globex) { InboundInvitation.count }).to eq(0)
    raw_columns = InboundInvitation.connection.select_one("SELECT subject, attendees FROM inbound_invitations WHERE id = #{invitation.id}")
    expect(raw_columns.values.join).not_to include("Radium", "marie@")
  end

  it "rejette sans réponse un organisateur inconnu, un expéditeur qui n'est pas l'organisateur, une entité ambiguë" do
    expect(ingest(outlook_invitation(organizer: "inconnu@acme.example"))).to eq(:rejected_unknown_organizer)
    expect(ingest(outlook_invitation(from: "pirate@evil.example"))).to eq(:rejected_unknown_organizer)
    expect(proposals).to be_empty
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  # Revue review_int11 (LOW, Axionyx 14/11 15h09) : deux comptes actifs à la même adresse d'expéditeur = AMBIGU, rejet et
  # audit « inbound.ambiguous » (sans adresse), jamais un choix arbitraire ; sauf si « boîte+slug » désigne l'entité.
  it "rejette deux comptes actifs à la même adresse, sauf si « boîte+slug » désigne l'entité sans ambiguïté" do
    with_tenant(globex) do
      create(:user, login: "d.favre.globex", email: "d.favre@acme.example").tap { |u| create(:role_assignment, user: u) }
    end
    ambiguous = -> { ActsAsTenant.without_tenant { AuditEvent.where(action: "inbound.ambiguous").to_a } }
    expect(ingest(outlook_invitation)).to eq(:rejected_unknown_organizer)
    expect(ambiguous.call.map { |e| [ e.tenant_id, JSON.parse(e.after) ] }).to eq([ [ nil, { "accounts" => 2 } ] ])
    expect(ambiguous.call.first.attributes.values.join(" ")).not_to include("d.favre@")
    expect(proposals).to be_empty
    expect(ingest(outlook_invitation(to: "visites+acme@acme.example"))).to have_attributes(host_user: host)
    expect(with_tenant(globex) { InboundInvitation.count }).to eq(0)
    expect(ambiguous.call.size).to eq(1)
  end

  it "choisit l'entité par l'adresse « boîte+slug », jamais une entité où l'organisateur ne pré-annonce pas" do
    expect(ingest(outlook_invitation(to: "visites+globex@acme.example"))).to eq(:rejected_unknown_organizer)
    expect(ingest(outlook_invitation(to: "visites+acme@acme.example"))).to be_a(InboundInvitation)
  end

  it "remplace la proposition en attente par la version suivante, ignore une version plus ancienne, retire une réunion annulée" do
    first = ingest(outlook_invitation(sequence: 0))
    second = ingest(outlook_invitation(sequence: 1, start: "20261120T140000", finish: "20261120T150000"))
    expect(first.reload.status).to eq("superseded")
    expect(second.starts_at).to eq(Time.utc(2026, 11, 20, 13))
    expect(ingest(outlook_invitation(sequence: 0, subject: "vieux"))).to eq(:outdated)
    expect(ingest(outlook_invitation(method: "CANCEL", sequence: 2))).to eq(:withdrawn)
    expect(proposals.map(&:status)).to eq(%w[superseded superseded])
  end

  it "ne laisse jamais une version non authentifiée remplacer une proposition authentifiée : les deux restent" do
    first = ingest(outlook_invitation(sequence: 0))
    second = ingest(outlook_invitation(sequence: 1, auth: false, start: "20261120T140000", finish: "20261120T150000"))
    expect([ first.reload.status, first.sender_authenticated, second.status, second.sender_authenticated ])
      .to eq([ "pending", true, "pending", false ])
    third = ingest(outlook_invitation(sequence: 2)) # version authentifiée : remplace l'une et l'autre
    expect([ first.reload.status, second.reload.status, third.status ]).to eq(%w[superseded superseded pending])
  end

  it "propose la modification ou l'annulation de la visite déjà confirmée pour la même réunion" do
    first = ingest(outlook_invitation)
    visit = with_tenant(acme) { create(:visit, site: create(:site, tenants: [ acme ]), host_user: first.host_user) }
    with_tenant(acme) { first.update!(status: "confirmed", visit: visit) }
    update = ingest(outlook_invitation(sequence: 1, start: "20261120T140000"))
    cancel = ingest(outlook_invitation(method: "CANCEL", sequence: 2))
    expect([ update.kind, update.visit, update.reload.status ]).to eq([ "request", visit, "superseded" ]) # remplacée par l'annulation
    expect([ cancel.kind, cancel.visit, cancel.status ]).to eq([ "cancel", visit, "pending" ])
    expect(with_tenant(acme) { visit.reload.status }).to eq("expected") # rien n'est annulé sans l'hôte
  end

  it "relève la boîte en job, range chaque message, retenu ou non" do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:invitations, :address).and_return(mailbox)
    Seuil::Adapters::Mailbox::Fake.deliver!(outlook_invitation)
    Seuil::Adapters::Mailbox::Fake.deliver!(outlook_invitation(organizer: "inconnu@acme.example"))
    Seuil::Adapters::Mailbox::Fake.deliver!("pas une invitation")
    outcomes = InboundInvitationsJob.perform_now
    expect(outcomes).to include("proposed" => 1, "rejected_unknown_organizer" => 1)
    expect(Seuil::Adapters::Mailbox::Fake.inbox).to be_empty
    expect(proposals.size).to eq(1)
  end

  # Résilience R4 (panne Microsoft 365 des 12-13/11) : boîte injoignable = retard, jamais une erreur ; l'arrivée et la
  # liste d'urgence n'en dépendent pas (la relève n'est faite que par ce job).
  it "ne lève rien quand la boîte IMAP ne répond pas, et relèvera au passage suivant" do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:invitations, :address).and_return(mailbox)
    broken = Seuil::Adapters::Mailbox::Imap.new(config: { imap_host: "imap.acme.example", imap_user: "u", imap_password: "p", address: mailbox })
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:mailbox).and_return(broken)
    allow(Net::IMAP).to receive(:new).and_raise(Net::OpenTimeout)
    logged = []
    allow(Rails.logger).to receive(:warn) { |line| logged << line }
    expect(InboundInvitationsJob.perform_now).to eq({})
    expect(logged.join).to include("invitations.unavailable")
  end

  # RGPD-02, RGPD-04 : propositions gardées 30 jours ; un visiteur effacé en est retiré.
  it "purge les propositions de plus de 30 jours et retire un visiteur effacé des propositions récentes" do
    old = travel_to(31.days.ago) { ingest(outlook_invitation) }
    recent = ingest(outlook_invitation(uid: "autre-reunion"))
    marie = with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example") }
    with_tenant(acme) { RetentionPurge.new.remove_visitor!(marie) }
    expect(with_tenant(acme) { recent.reload.attendees.map { |a| a["email"] } }).to eq([ "pierre@radium.example" ])
    with_tenant(acme) { RetentionPurge.new.run! }
    expect(with_tenant(acme) { InboundInvitation.pluck(:id) }).to eq([ recent.id ])
    expect(old.class).to eq(InboundInvitation)
  end
end
