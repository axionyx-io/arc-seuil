# frozen_string_literal: true

require "rails_helper"

# Jetons remis à la borne et au visiteur CHIFFRÉS, plus seulement signés (cadre
# d'Axionyx du 28/11 20h4x, règle 5) : décodé en base64, segment par segment, un jeton ne révèle ni login, ni nom, ni
# e-mail, ni identifiant, ni finalité. Altéré, d'une autre finalité ou échu : refusé. Ancien format signé (QR déjà
# imprimés ou envoyés par e-mail) : encore lu jusqu'à son échéance, jamais écrit, et jamais à partir de
# Seuil::SealedToken::LEGACY_SIGNED_UNTIL (fin de transition, 30 jours).
# Exigences couvertes : SECU-01, SECU-09, KIO-03, KIO-04, KIO-07, KIO-09, VIS-03, OPT-02, OPT-03, ADM-08.
RSpec.describe Seuil::SealedToken, :roles do
  let(:acme) { create(:tenant, :acme, wallet_pass: true) } # V2-8 : pass activé par l'entité (coupé par défaut)
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:host) { with_tenant(acme) { create(:user, name: "Paul Langevin", login: "demo.hote", email: "demo.hote@acme.example") } }
  let(:visitor) { with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie.curie@radium.example") } }
  let(:visit) { with_tenant(acme) { create(:visit, site: site, scheduled_at: 2.hours.from_now, host_user: host) } }
  let(:invited) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: visitor) } }
  let(:check_in) { with_tenant(acme) { create(:check_in, visit: visit, visitor: visitor, site: site) } }
  let(:employee_code) { with_tenant(acme) { create(:employee_qr_code, user: host) } }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!; VisitorType.find_by!(key: "visitor") } }
  let(:before_cutoff) { described_class::LEGACY_SIGNED_UNTIL - 2.days }

  # Tout ce qu'un décodage base64 (url-safe ou standard) de chaque segment laisse lire, plus le jeton brut.
  def readable(token)
    segments = token.split("--")
    decoded = segments.map do |segment|
      padded = segment + ("=" * ((4 - (segment.length % 4)) % 4))
      [ (Base64.urlsafe_decode64(padded) rescue ""), (Base64.decode64(segment) rescue "") ].join(" ")
    end
    ([ token ] + decoded).join(" ").force_encoding("BINARY")
  end

  def secrets
    [ "demo.hote", "Langevin", "Curie", "marie.curie", "acme.example", acme.public_id, site.public_id, invited.public_id,
      check_in.public_id, employee_code.public_id, visitor_type.public_id, "arrival", "departure", "employee", "kiosk",
      "wallet", "_rails", "\"id\"", "\"exp\"" ].map { |s| s.to_s.dup.force_encoding("BINARY") }
  end

  def expect_nothing_readable(token, kind)
    leaks = secrets.select { |secret| readable(token).include?(secret) }
    expect(leaks).to eq([]), "jeton #{kind} lisible une fois décodé : #{leaks.inspect}"
  end

  def tamper(token)
    token.dup.tap { |t| t[t.length / 3] = t[t.length / 3] == "A" ? "B" : "A" }
  end


  def legacy_qr(exp, purpose = "arrival")
    Rails.application.message_verifier(:qr).generate({ "id" => invited.public_id, "t" => acme.public_id, "exp" => exp.to_i }, purpose: purpose)
  end

  def legacy_host(expires_in: 30.minutes)
    Rails.application.message_verifier(:kiosk_host).generate({ "l" => "demo.hote", "t" => acme.public_id }, purpose: "kiosk_host", expires_in: expires_in)
  end

  def legacy_preview(exp: 10.minutes.from_now)
    payload = { "t" => acme.public_id, "s" => site.public_id, "v" => visitor_type.public_id, "exp" => exp.to_i }
    Rails.application.message_verifier(:kiosk_preview).generate(payload, purpose: "kiosk_preview")
  end

  def legacy_wallet(expires_at: 1.day.from_now)
    Rails.application.message_verifier(:wallet).generate({ "id" => invited.public_id, "t" => acme.public_id, "s" => visit.scheduled_at.to_i },
                                                         purpose: WalletPass::LINK_PURPOSE, expires_at: expires_at)
  end

  def wallet_token
    allow(WalletPass).to receive(:simulated?).and_return(true)
    with_tenant(acme) { WalletPass.link_token(invited) }
  end

  it "ne laisse rien lire d'un jeton décodé : QR d'arrivée, de sortie, d'employé, hôte choisi, aperçu, pass visiteur", :aggregate_failures do
    tokens = with_tenant(acme) do
      { arrival: QrToken.arrival(invited, origin: "invitation"), departure: QrToken.departure(check_in), employee: QrToken.employee(employee_code),
        host: TenantDirectory.host_token("demo.hote", acme),
        preview: KioskPreview.issue(tenant: acme, site: site, visitor_type: visitor_type).first }
    end
    tokens[:wallet] = wallet_token
    tokens.each do |kind, token|
      expect(token).to be_present, kind.to_s
      expect_nothing_readable(token, kind)
    end
  end

  describe "QR (QrToken)" do
    it "lit son propre jeton, refuse un jeton altéré, d'une autre finalité ou échu" do
      with_tenant(acme) do
        token = QrToken.arrival(invited, origin: "invitation")
        payload = QrToken.verify!(token, :arrival)
        expect([ payload.public_id, payload.tenant_public_id, payload.slot ]).to eq([ invited.public_id, acme.public_id, visit.scheduled_at.to_i ])
        expect { QrToken.verify!(tamper(token), :arrival) }.to raise_error(QrToken::Rejected) { |e| expect(e.reason).to eq("invalid") }
        expect { QrToken.verify!(token, :departure) }.to raise_error(QrToken::Rejected) { |e| expect(e.reason).to eq("purpose") }
        expired = QrToken.arrival(invited, expires_at: 1.minute.ago, origin: "invitation")
        expect { QrToken.verify!(expired, :arrival) }.to raise_error(QrToken::Rejected) { |e| expect(e.reason).to eq("expired") }
      end
    end

    it "lit encore un QR signé de l'ancien format jusqu'à son échéance, jamais au-delà, avec sa finalité (avant la fin de transition)" do
      travel_to(before_cutoff) do
        with_tenant(acme) do
          expect(QrToken.verify!(legacy_qr(1.day.from_now), :arrival).public_id).to eq(invited.public_id)
          expect { QrToken.verify!(legacy_qr(1.minute.ago), :arrival) }.to raise_error(QrToken::Rejected) { |e| expect(e.reason).to eq("expired") }
          expect { QrToken.verify!(legacy_qr(1.day.from_now, "departure"), :arrival) }.to raise_error(QrToken::Rejected) { |e| expect(e.reason).to eq("purpose") }
          expect { QrToken.verify!(tamper(legacy_qr(1.day.from_now)), :arrival) }.to raise_error(QrToken::Rejected)
        end
      end
    end
  end

  describe "hôte choisi à la borne (TenantDirectory.host_token)" do
    it "rend le login à la même entité seulement, refuse un jeton altéré ou échu (30 min), lit l'ancien format" do
      token = TenantDirectory.host_token("demo.hote", acme)
      expect(TenantDirectory.host_from_token(token, acme)).to eq("demo.hote")
      expect(TenantDirectory.host_from_token(token, globex)).to be_nil
      expect(TenantDirectory.host_from_token(tamper(token), acme)).to be_nil
      expect(TenantDirectory.host_from_token(described_class.generate(:kiosk_host, { "l" => "demo.hote", "t" => acme.public_id }, purpose: "autre"), acme)).to be_nil
      travel(31.minutes) { expect(TenantDirectory.host_from_token(token, acme)).to be_nil }
    end

    it "lit l'ancien format jusqu'à son échéance de 30 min (avant la fin de transition)" do
      legacy = travel_to(before_cutoff) { legacy_host }
      travel_to(before_cutoff) { expect(TenantDirectory.host_from_token(legacy, acme)).to eq("demo.hote") }
      travel_to(before_cutoff + 31.minutes) { expect(TenantDirectory.host_from_token(legacy, acme)).to be_nil }
    end
  end

  describe "aperçu de la borne (KioskPreview)" do
    it "ouvre l'aperçu de son jeton, refuse un jeton altéré ou échu, lit l'ancien format" do
      token, = KioskPreview.issue(tenant: acme, site: site, visitor_type: visitor_type)
      expect(KioskPreview.verify!(token).site).to eq(site)
      expect { KioskPreview.verify!(tamper(token)) }.to raise_error(KioskPreview::Rejected)
      travel(11.minutes) { expect { KioskPreview.verify!(token) }.to raise_error(KioskPreview::Rejected) { |e| expect(e.reason).to eq("expired") } }
      travel_to(before_cutoff) { expect(KioskPreview.verify!(legacy_preview).site).to eq(site) }
    end
  end

  describe "lien du pass visiteur (WalletPass.link_token)" do
    it "retrouve la participation de son jeton, refuse un jeton altéré, lit l'ancien format" do
      token = wallet_token
      expect(WalletPass.resolve(token)).to eq(invited)
      expect(WalletPass.resolve(tamper(token))).to be_nil
      travel_to(before_cutoff) { expect(WalletPass.resolve(legacy_wallet)).to eq(invited) }
    end
  end

  # Fin de la transition (G5 finale d'Axionyx du 28/11 22h49, correctif 5) : à partir de LEGACY_SIGNED_UNTIL, un jeton
  # signé de l'ancien format est refusé comme un jeton invalide, même si sa propre échéance est plus lointaine (QR
  # d'employé : un an) ; les jetons chiffrés restent lus.
  describe "fin de la transition (LEGACY_SIGNED_UNTIL)" do
    it "refuse tout jeton signé de l'ancien format à partir de la date, garde les jetons chiffrés" do
      qr, host, preview, wallet = travel_to(before_cutoff) do
        [ legacy_qr(1.year.from_now), legacy_host(expires_in: 1.year), legacy_preview(exp: 1.year.from_now), legacy_wallet(expires_at: 1.year.from_now) ]
      end
      sealed = with_tenant(acme) { QrToken.arrival(invited, expires_at: 1.year.from_now, origin: "invitation") }
      travel_to(described_class::LEGACY_SIGNED_UNTIL - 1.second) do
        with_tenant(acme) { expect(QrToken.verify!(qr, :arrival).public_id).to eq(invited.public_id) }
      end
      travel_to(described_class::LEGACY_SIGNED_UNTIL) do
        with_tenant(acme) do
          expect { QrToken.verify!(qr, :arrival) }.to raise_error(QrToken::Rejected) { |e| expect(e.reason).to eq("invalid") }
          expect(QrToken.verify!(sealed, :arrival).public_id).to eq(invited.public_id)
        end
        expect(TenantDirectory.host_from_token(host, acme)).to be_nil
        expect { KioskPreview.verify!(preview) }.to raise_error(KioskPreview::Rejected) { |e| expect(e.reason).to eq("invalid") }
        expect(WalletPass.resolve(wallet)).to be_nil
      end
    end
  end
end
