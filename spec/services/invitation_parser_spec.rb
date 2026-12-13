# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-11, VIS-15 (lecture d'une invitation de réunion d'Outlook : fuseau Windows, organisateur,
# participants, mise à jour et annulation par UID ; authentification de l'expéditeur lue, jamais suffisante).
RSpec.describe InvitationParser do
  before { trust_authserv! }

  it "lit une invitation d'Outlook : heure du fuseau Windows en UTC, durée, objet, lieu, organisateur et participants" do
    parsed = described_class.parse(outlook_invitation)
    expect(parsed).to have_attributes(method: "REQUEST", sequence: 0, starts_at: Time.utc(2026, 11, 20, 9, 0), duration_min: 90,
                                      subject: "Revue de projet avec Radium", location: "Salle Jura", organizer: "d.favre@acme.example",
                                      from: "d.favre@acme.example", authenticated: true)
    expect(parsed.attendees.map { |a| [ a["name"], a["email"] ] })
      .to include([ "Marie Curie", "marie@radium.example" ], [ "Pierre Curie", "pierre@radium.example" ])
  end

  it "suit l'heure d'été du fuseau, et laisse l'heure vide pour un fuseau inconnu" do
    expect(described_class.parse(outlook_invitation(start: "20260715T100000", finish: "20260715T110000")).starts_at).to eq(Time.utc(2026, 7, 15, 8))
    expect(described_class.parse(outlook_invitation(tzid: "Planète Mars")).starts_at).to be_nil
  end

  it "lit l'annulation et la version suivante de la même réunion" do
    expect(described_class.parse(outlook_invitation(method: "CANCEL", sequence: 2))).to have_attributes(method: "CANCEL", sequence: 2)
  end

  # Revue 4361564 (MEDIUM) et règle Axionyx du 14/11 10h21 : « authentifié » = dmarc=pass pour le domaine EXACT de From,
  # lu dans l'en-tête de notre serveur ; SPF ou DKIM seuls, ou un autre domaine, jamais.
  it "ne tient l'expéditeur pour authentifié que sur dmarc=pass aligné sur le domaine de From" do
    ours = ->(results) { "Authentication-Results: #{OutlookInvitations::AUTHSERV_ID}; #{results}\r\n" + outlook_invitation(auth: false) }
    expect(described_class.parse(outlook_invitation(auth: false)).authenticated).to be(false)
    # spf=pass (enveloppe de l'attaquant) et dkim=pass d'un domaine voisin, mais dmarc=fail pour acme.example.
    attack = "dkim=pass header.d=acme.example.attaquant.example header.s=s1; spf=pass smtp.mailfrom=attaquant.example; " \
             "dmarc=fail header.from=acme.example"
    expect(described_class.parse(ours.call(attack)).authenticated).to be(false)
    expect(described_class.parse(ours.call("spf=pass smtp.mailfrom=acme.example; dkim=pass header.d=acme.example")).authenticated).to be(false)
    # dmarc=pass, mais pour un autre domaine que celui de From (ou un suffixe).
    expect(described_class.parse(ours.call("dmarc=pass header.from=acme.example.attaquant.example")).authenticated).to be(false)
    expect(described_class.parse(ours.call("dmarc=pass header.from=autre.example")).authenticated).to be(false)
    # dmarc=pass aligné, commentaire du serveur compris : authentifié.
    expect(described_class.parse(ours.call("spf=fail; dmarc=pass (p=reject dis=none) header.from=acme.example")).authenticated).to be(true)
    # From à plusieurs adresses : jamais authentifié, même avec dmarc=pass pour la première.
    two = ours.call("dmarc=pass header.from=acme.example").sub(/^From: [^\r\n]*/, "From: David Favre <d.favre@acme.example>, Pirate <x@pirate.example>")
    expect(described_class.parse(two).authenticated).to be(false)
  end

  it "écarte un message sans calendrier, une méthode inattendue ou un message trop gros" do
    expect { described_class.parse("From: a@b.example\r\nSubject: x\r\n\r\nbonjour") }.to raise_error(InvitationParser::Invalid, "no_calendar")
    expect { described_class.parse(outlook_invitation(method: "REPLY")) }.to raise_error(InvitationParser::Invalid, "method")
    expect { described_class.parse("x" * (InvitationParser::MAX_BYTES + 1)) }.to raise_error(InvitationParser::Invalid, "too_large")
  end

  # RFC 8601 (revue d563ba9, MEDIUM) : seul le premier Authentication-Results, posé par NOTRE serveur (authserv-id
  # réglé), fait foi ; un en-tête écrit par l'expéditeur n'authentifie jamais.
  it "ne croit que l'en-tête posé par notre serveur de réception, jamais un en-tête forgé par l'expéditeur" do
    forged = "Authentication-Results: #{OutlookInvitations::AUTHSERV_ID}; dkim=pass header.d=acme.example; dmarc=pass header.from=acme.example\r\n"
    ours_failed = "Authentication-Results: #{OutlookInvitations::AUTHSERV_ID}; dkim=none; spf=fail smtp.mailfrom=acme.example; dmarc=fail\r\n"
    # Notre serveur (en haut) dit « échec » ; l'en-tête forgé par l'expéditeur, en dessous, dit « réussi ».
    expect(described_class.parse(ours_failed + forged + outlook_invitation(auth: false)).authenticated).to be(false)
    # Seul un en-tête d'un autre serveur (le nôtre n'a rien posé) : ignoré.
    foreign = forged.sub(OutlookInvitations::AUTHSERV_ID, "mx.pirate.example")
    expect(described_class.parse(foreign + outlook_invitation(auth: false)).authenticated).to be(false)
    # Notre serveur, dmarc=pass pour le domaine de From : authentifié ; sans authserv-id réglé : jamais.
    expect(described_class.parse(forged + outlook_invitation(auth: false)).authenticated).to be(true)
    trust_authserv!("")
    expect(described_class.parse(outlook_invitation).authenticated).to be(false)
  end
end
