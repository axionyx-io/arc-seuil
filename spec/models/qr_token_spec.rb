# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-03, KIO-14, SECU-10 (décision Axionyx du 02/12 22h28, format commun avec le lot A) :
# l'origine d'un jeton d'arrivée est scellée dans la charge chiffrée, jamais lisible ni modifiable par le client.
RSpec.describe QrToken do
  let(:acme) { create(:tenant, :acme) }
  let(:visit_visitor) { with_tenant(acme) { create(:visit_visitor) } }

  it "l'origine est OBLIGATOIRE : QrToken.arrival sans origin lève ArgumentError (aucun défaut)" do
    expect { with_tenant(acme) { described_class.arrival(visit_visitor) } }.to raise_error(ArgumentError, /origin/)
    expect { described_class.generate(:arrival, visit_visitor.public_id, acme, 1.hour.from_now) }.to raise_error(ArgumentError)
  end

  it "un jeton d'invitation porte l'origine « invitation »" do
    token = with_tenant(acme) { described_class.arrival(visit_visitor, origin: QrToken::INVITATION) }
    expect(described_class.verify!(token, :arrival).origin).to eq("invitation")
  end

  it "la recherche par nom scelle « name_search »" do
    token = with_tenant(acme) { described_class.arrival(visit_visitor, expires_at: 15.minutes.from_now, origin: QrToken::NAME_SEARCH) }
    expect(described_class.verify!(token, :arrival).origin).to eq("name_search")
  end

  it "un jeton émis avant (sans origine) se lit avec une origine nulle" do
    token = Seuil::SealedToken.generate(:qr, { "id" => visit_visitor.public_id, "t" => acme.public_id, "exp" => 1.hour.from_now.to_i }, purpose: :arrival)
    expect(described_class.verify!(token, :arrival).origin).to be_nil
  end

  it "liste fermée : email et returning (réservés au lot A) acceptés ; hors catalogue refusée à l'émission, ignorée à la lecture" do
    %w[email returning].each do |origin|
      expect(described_class.verify!(with_tenant(acme) { described_class.arrival(visit_visitor, origin: origin) }, :arrival).origin).to eq(origin)
    end
    expect { with_tenant(acme) { described_class.arrival(visit_visitor, origin: "qr") } }.to raise_error(ArgumentError)
    expect { with_tenant(acme) { described_class.arrival(visit_visitor, origin: "search") } }.to raise_error(ArgumentError)
    expect { described_class.generate(:departure, visit_visitor.public_id, acme, 1.hour.from_now, origin: "invitation") }.to raise_error(ArgumentError)
    token = Seuil::SealedToken.generate(:qr, { "id" => visit_visitor.public_id, "t" => acme.public_id, "exp" => 1.hour.from_now.to_i, "o" => "qr" },
                                        purpose: :arrival)
    expect(described_class.verify!(token, :arrival).origin).to be_nil
  end

  # Carte A × 14 : le jeton « returning » du lot A est ACCEPTÉ à l'émission et lu tel que A l'émet.
  describe "jeton « returning » (lot A, V2-2)" do
    let(:visitor) { with_tenant(acme) { create(:visitor) } }

    it "QrToken.returning l'émet avec l'origine « returning », 15 minutes, finalité :returning" do
      token = with_tenant(acme) { described_class.returning(visitor, origin: QrToken::RETURNING) }
      payload = described_class.verify!(token, :returning)
      expect([ payload.purpose, payload.origin, payload.public_id, payload.tenant_public_id ]).to eq([ :returning, "returning", visitor.public_id, acme.public_id ])
      expect(payload.expires_at).to be_within(5.seconds).of(15.minutes.from_now)
      expect { described_class.verify!(token, :arrival) }.to raise_error(QrToken::Rejected) { |error| expect(error.reason).to eq("purpose") }
    end

    it "un jeton construit comme le lot A (charge { id, t, exp, o }) se lit avec l'origine « returning »" do
      token = Seuil::SealedToken.generate(:qr, { "id" => visitor.public_id, "t" => acme.public_id, "exp" => 15.minutes.from_now.to_i, "o" => "returning" },
                                          purpose: :returning)
      expect(described_class.verify!(token, :returning).origin).to eq("returning")
    end

    it "QrToken.returning a la signature du lot A : origin: obligatoire, « returning » seulement" do
      expect { with_tenant(acme) { described_class.returning(visitor) } }.to raise_error(ArgumentError, /origin/)
      expect { with_tenant(acme) { described_class.returning(visitor, origin: "invitation") } }.to raise_error(ArgumentError)
    end

    it "finalité :returning : origine « returning » obligatoire, aucune autre" do
      [ nil, "invitation", "email", "qr" ].each do |origin|
        expect { described_class.generate(:returning, visitor.public_id, acme, 15.minutes.from_now, origin: origin) }.to raise_error(ArgumentError), origin.inspect
      end
    end
  end

  it "l'origine n'est pas lisible dans le jeton (charge chiffrée)" do
    token = with_tenant(acme) { described_class.arrival(visit_visitor, origin: QrToken::INVITATION) }
    expect(token).not_to include("invitation", "origin")
  end
end
