# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13 (contrôle qualité du 28/11, Axionyx 20h19 et 20h36), VIS-05, NOT-02, SECU-09.
# Page du visiteur /visit/:token : ouverte dans la langue GARDÉE pour ce visiteur ; la langue choisie sur la page est
# gardée (jeton signé seul, sans consommer le lien, journalisée) et suivie par l'envoi suivant ; un règlement sans
# version dans sa langue est affiché dans la langue de repli AVEC une mention, et la signature porte cette langue.
RSpec.describe "Page du visiteur : langue gardée et choisie (ADM-13)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let!(:safety) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité", "de" => "Sicherheit" },
                      body_i18n: { "fr" => "Casque **obligatoire**", "de" => "Helm **Pflicht**" })
    end
  end
  let(:invited) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: visit, locale: "de",
                             visitor: create(:visitor, first_name: "Hans", last_name: "Muster", email: "hans@muster.example"))
    end
  end
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }

  def issue(purpose = "sign") = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: purpose) }.last

  def context_of(body) = JSON.parse(Nokogiri::HTML5(body).at_css("#visit")["data-context"])

  it "s'ouvre dans la langue gardée du visiteur (DE), sans paramètre ni navigateur allemand" do
    get "/visit/#{issue}", headers: { "Accept-Language" => "fr-CH,fr;q=0.9" }
    expect(response.body).to include('<html lang="de"')
    context = context_of(response.body)
    expect(context).to include("locale" => "de", "can_change_locale" => true)
    expect(context["policies"].sole).to include("title" => "Sicherheit", "locale" => "de", "fallback" => false)
  end

  it "garde la langue choisie sur la page sans consommer le lien, la journalise, et le rappel suivant la suit" do
    token = issue
    post "/visit/#{token}/locale", params: { locale: "en" }, as: :json
    expect(response).to have_http_status(:ok)
    with_tenant(acme) do
      expect([ invited.reload.locale, invited.visitor.reload.locale ]).to eq(%w[en en])
      expect(AuditEvent.where(action: "visit.visitor_locale").sole.after_data).to eq("locale" => "en", "via" => "link")
      VisitReminder.remind!(invited, Time.current, acme)
      expect(Notification.where(template: "visitor_mailer.reminder").sole.locale).to eq("en")
    end
    get "/visit/#{token}" # lien toujours valable, page désormais en anglais
    expect(response).to have_http_status(:ok)
    expect(context_of(response.body)["locale"]).to eq("en")
  end

  # Contrôle d'Axionyx du 28/11 (410 du lien de Klara : réémis par le RAPPEL, VisitorMailer#visitor_link, pas par le choix
  # de langue) : changer deux fois de langue n'use, ne révoque ni ne réémet le lien ; le MÊME lien se recharge.
  it "garde le même lien valable après deux changements de langue (ni usé, ni révoqué, ni réémis)" do
    token = issue
    get "/visit/#{token}"
    %w[en fr].each { |locale| post "/visit/#{token}/locale", params: { locale: locale }, as: :json }
    get "/visit/#{token}"
    expect([ response.status, context_of(response.body)["locale"] ]).to eq([ 200, "fr" ])
    with_tenant(acme) do
      expect(VisitLink.where(visit: invited.visit).pluck(:uses_left, :used_at, :revoked_at)).to eq([ [ 1, nil, nil ] ])
      expect(AuditEvent.where(action: %w[visit_link.issued visit_link.revoked]).count).to eq(0) # aucun lien réémis ni révoqué
    end
  end

  it "affiche un règlement sans version EN dans sa version de repli avec la mention, et signe cette version" do
    with_tenant(acme) { invited.update!(locale: "en") }
    token = issue
    get "/visit/#{token}"
    policy = context_of(response.body)["policies"].sole
    expect(policy).to include("title" => "Sécurité", "locale" => "fr", "fallback" => true)
    expect(policy["html"]).to include("<strong>obligatoire</strong>")
    post "/visit/#{token}/signatures", params: { signature: png, policies: [ { id: safety.public_id, version: 1 } ] }
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      signature = Signature.sole
      expect([ signature.locale, signature.policy_sha256 ]).to eq([ "fr", safety.content_sha256("fr") ])
    end
  end

  it "refuse une langue inconnue sans rien changer" do
    post "/visit/#{issue}/locale", params: { locale: "xx" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    with_tenant(acme) { expect(invited.reload.locale).to eq("de") }
  end
end
