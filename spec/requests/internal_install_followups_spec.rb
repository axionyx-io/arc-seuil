# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-03, NOT-07, OPT-03, VIS-14, V2-7, V2-8, V2-9, V2-6b, décisions d'Axionyx 19h45
# (motif) et 19h50 (M3), défaut mineur du contrôle au geste (page blanche du Wallet refusé).
# - Installation interne : le TEXTE de confidentialité de l'entité est dans l'invitation (texte et HTML), sans aucun lien ;
#   l'accord SMS durable se donne à la tablette (spec/requests/sms_consent_per_use_spec.rb) ;
# - lien Wallet refusé : la page « Lien expiré » habituelle, en FR/DE/EN, jamais une page blanche ;
# - « Inclure le motif dans l'invitation » : réglage d'entité, désactivé par défaut, journalisé.
RSpec.describe "Installation interne et suites du lot B", :roles do
  let(:acme) { create(:tenant, :acme, internal_install: true) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:visitor) { with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41791234567") } }

  def participation(at: 3.days.from_now)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: at, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: visitor)
    end
  end

  it "met le texte de confidentialité de l'entité dans l'invitation, sans lien" do
    acme.update!(privacy_text: { "fr" => "Vos données restent chez Acme SA, 12 mois au plus." })
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    [ mail.text_part.decoded, mail.html_part.decoded ].each do |body|
      expect(body).to include("Comment vos données sont traitées", "Vos données restent chez Acme SA, 12 mois au plus.")
      expect(body).not_to match(%r{https?://})
    end
  end

  # Accord SMS (M3) : remplacé par la décision d'Axionyx du 02/12 21h33 (accord PAR USAGE, lu à l'envoi, jamais recopié
  # dans les visites) ; prouvé par spec/requests/sms_consent_per_use_spec.rb et spec/requests/kiosk/sms_consent_offer_spec.rb.

  it "répond à un lien Wallet refusé par la page « Lien expiré » dans la langue du lien" do
    allow(WalletPass).to receive(:simulated?).and_return(true)
    acme.update!(internal_install: false, wallet_pass: true)
    token = WalletPass.link_token(participation)
    acme.update!(wallet_pass: false)
    { "fr" => "Lien expiré", "de" => "abgelaufen", "en" => "expired" }.each do |locale, words|
      get "/visit/wallet/#{token}/preview", params: { locale: locale }
      expect(response).to have_http_status(:gone)
      expect(response.body).to include(%(lang="#{locale}")).and match(/#{words}/i)
    end
  end

  it "« Inclure le motif dans l'invitation » : désactivé par défaut, réglé depuis l'écran de l'entité et journalisé" do
    expect(create(:tenant, :globex).include_purpose).to be(false)
    map_groups!(acme)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { include_purpose: true } }, as: :json
    expect(response.parsed_body["tenant"]).to include("include_purpose" => true)
    event = CrossTenant::AuditTrail.events_for(acme).find { |e| e.action == "tenant.updated" }
    expect(event.after_data["fields"]).to eq([ "include_purpose" ])
  end
end
