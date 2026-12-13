# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, OPT-03, KIO-14, RGPD-03, VIS-08, VIS-13, NOT-07, V2-7, V2-8 (Axionyx 02/12 : « on va prendre
# le code en interne et il n'y aura pas de lien à l'externe. Donc, il ne faut pas pouvoir le faire […] Il faut que ce soit
# paramétrable de l'activer ou pas, de manière générale pour l'entité »), décisions Q7, E3 et G3 d'Axionyx.
# Trois réglages d'ENTITÉ : « Installation interne : aucun lien externe » (coupe TOUT lien public), « Signature du
# règlement avant la venue » et « Pass Wallet » (coupé par défaut), ces deux derniers seulement hors installation
# interne. Preuves : e-mails rendus et lus (texte, HTML et rendez-vous), liens extraits un par un ; anciens liens refusés
# comme expirés ; page de confidentialité ; QR « continuer sur mon téléphone » du kiosque ; deux entités du même site
# réglées différemment ; changement journalisé.
RSpec.describe "Liens publics de l'entité : interne, signature à l'avance, Wallet (V2-7, V2-8)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }

  before do
    # Pass Wallet en simulation (aucun compte Apple ni Google en test) : seul le réglage de l'entité décide.
    allow(WalletPass).to receive(:simulated?).and_return(true)
    [ acme, globex ].each do |tenant|
      with_tenant(tenant) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Casque **obligatoire**" }) }
    end
  end

  def participation_for(tenant)
    with_tenant(tenant) do
      type = VisitorType.install_defaults!.find { |t| t.screen?(:policy) && t.pre_visit? } || VisitorType.install_defaults!.find { |t| t.screen?(:policy) }
      visit = create(:visit, site: hall, visitor_type: type, scheduled_at: 3.days.from_now, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
  end

  # Tout le texte que reçoit le visiteur : texte, HTML et l'événement d'agenda (DESCRIPTION, X-ALT-DESC).
  def invitation_text(participation)
    mail = with_tenant(participation.tenant) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    mail = Mail.new(mail.encoded)
    [ mail, [ mail.text_part.decoded, mail.html_part.decoded, MeetingMime.calendar(mail).decoded.gsub(/\r\n[ \t]/, "") ].join("\n") ]
  end

  def links(text) = text.scan(%r{https?://[^\s"<>\\]+}).uniq

  it "par défaut (externe) : lien d'annulation, de signature, confidentialité en ligne ; pas de pass Wallet (coupé par défaut)" do
    expect([ acme.internal_install, acme.policy_presign, acme.wallet_pass ]).to eq([ false, true, false ])
    _mail, text = invitation_text(participation_for(acme))
    found = links(text)
    expect(found).to include(a_string_matching(%r{/visit/[^/]+\?locale=fr\z})) # page personnelle (annulation, signature…)
    expect(found).to include(a_string_matching(%r{/visit/privacy/}))
    expect(found.grep(/wallet/)).to eq([])
    expect(text).to include("Gagnez du temps")
  end

  it "pass Wallet activé : le lien apparaît ; coupé ensuite : l'ancien lien est refusé (410)" do
    acme.update!(wallet_pass: true)
    _mail, text = invitation_text(participation_for(acme))
    wallet = links(text).grep(/wallet/).first
    expect(wallet).to be_present
    get URI(wallet).request_uri
    expect(response).to have_http_status(:ok)
    acme.update!(wallet_pass: false)
    get URI(wallet).request_uri
    expect(response).to have_http_status(:gone)
  end

  it "signature à l'avance coupée : ni « Gagnez du temps » ni lien de signature ; l'ancien lien ne signe plus ; l'annulation reste" do
    participation = participation_for(acme)
    sign_token = with_tenant(acme) { VisitorLinks.issue!(participation.visit, participation.visitor, "sign", channel: "email") }.last
    acme.update!(policy_presign: false)
    expect { invitation_text(participation) }.not_to(change { with_tenant(acme) { VisitLink.where(purpose: "sign").count } })
    _mail, text = invitation_text(participation)
    expect(text).not_to include("Gagnez du temps")
    expect(links(text)).to include(a_string_matching(%r{/visit/[^/]+\?locale=fr\z})) # annulation
    post "/visit/#{sign_token}/signatures", params: { signature: png, policies: [ { id: with_tenant(acme) { Policy.sole.public_id }, version: 1 } ] }
    expect(response).to have_http_status(:gone)
    expect(with_tenant(acme) { Signature.count }).to eq(0)
    # Le règlement reste à signer : il le sera à la tablette, à l'arrivée.
    expect(with_tenant(acme) { PolicySigning.pending(hall.site_tenant_for(acme), participation.visitor).map(&:kind) }).to eq([ "safety" ])
  end

  it "installation interne : aucun lien public nulle part (même signature et Wallet activés), le QR d'arrivée reste" do
    participation = participation_for(acme)
    old_cancel = with_tenant(acme) { VisitorLinks.issue!(participation.visit, participation.visitor, "cancel", channel: "email") }.last
    acme.update!(wallet_pass: true)
    _mail, text = invitation_text(participation)
    old_wallet = links(text).grep(/wallet/).first
    expect(old_wallet).to be_present
    acme.update!(internal_install: true)

    mail, text = invitation_text(participation)
    expect(links(text)).to eq([]) # aucune URL, ni /visit/, ni wallet, ni confidentialité
    expect(text).not_to include("/visit/", "wallet", "Gagnez du temps")
    # G3 : le QR d'arrivée reste, en image dans l'e-mail et dans l'événement d'agenda.
    qr = mail.attachments.find(&:inline?)
    expect(qr&.mime_type).to eq("image/png")
    expect(MeetingMime.calendar(mail).decoded.gsub(/\r\n[ \t]/, "")).to include("ATTACH;FMTTYPE=image/png")
    # Anciens liens : comme expirés ; page de confidentialité : 404 neutre.
    statuses = [ [ :get, "/visit/#{old_cancel}" ], [ :post, "/visit/#{old_cancel}/cancellation" ], [ :get, URI(old_wallet).request_uri ],
                 [ :get, "/visit/privacy/#{acme.public_id}" ] ].map { |verb, path| public_send(verb, path) && response.status }
    expect(statuses).to eq([ 410, 410, 410, 404 ])
    expect(with_tenant(acme) { participation.reload.status }).to eq("expected")
    # Le back-office ne propose plus aucun lien pour ce visiteur.
    expect(with_tenant(acme) { VisitorLinks.purposes(participation.visit, participation.visitor) }).to eq([])
  end

  it "rappel et modification en installation interne : aucun lien non plus" do
    participation = participation_for(acme)
    acme.update!(internal_install: true, wallet_pass: true)
    %i[reminder updated].each do |action|
      mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation, calendar: []).public_send(action).message }
      body = [ mail.text_part.decoded, mail.html_part.decoded, MeetingMime.calendar(mail)&.decoded.to_s ].join
      expect(links(body)).to eq([]), action.to_s
    end
  end

  it "deux entités du même site : Acme interne sans lien, Globex externe avec ses liens" do
    acme.update!(internal_install: true)
    _mail, acme_text = invitation_text(participation_for(acme))
    _mail, globex_text = invitation_text(participation_for(globex))
    expect(links(acme_text)).to eq([])
    expect(links(globex_text)).to include(a_string_matching(%r{/visit/}))
  end

  it "journalise le changement (tenant.updated) depuis l'écran de l'entité" do
    map_groups!(acme)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { internal_install: true, wallet_pass: true, policy_presign: false } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["tenant"]).to include("internal_install" => true, "wallet_pass" => true, "policy_presign" => false)
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "tenant.updated" }
    expect(event.after_data["fields"]).to contain_exactly("internal_install", "policy_presign", "wallet_pass")
  end

  describe "kiosque : QR « continuer sur mon téléphone » (KIO-14, décision E3)" do
    let(:kiosk) { create(:kiosk, site: hall) }

    before do
      map_groups!(acme)
      post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    end

    it "proposé quand toutes les entités du kiosque sont externes ; retiré et refusé dès qu'une est interne" do
      get "/kiosk/state", headers: { "Accept" => "application/json" }
      expect(response.parsed_body["remote_allowed"]).to be(true)
      post "/kiosk/remote"
      expect(response).to have_http_status(:ok)

      globex.update!(internal_install: true)
      get "/kiosk/state", headers: { "Accept" => "application/json" }
      expect(response.parsed_body["remote_allowed"]).to be(false)
      post "/kiosk/remote"
      expect(response).to have_http_status(:not_found)
    end
  end
end
