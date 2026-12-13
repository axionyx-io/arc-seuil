# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, VIS-08, VIS-14, SECU-09, ADM-13. CI finale du 28/11 : chaque e-mail au
# visiteur réémet ses liens et révoque les précédents de même finalité ; le lien d'un ANCIEN e-mail menait à « lien
# expiré, demandez à votre hôte », trompeur. Un lien révoqué parce qu'un plus récent de même finalité l'a remplacé
# (raison « replaced » enregistrée à la révocation) dit « Ce lien a été remplacé : utilisez le lien de votre dernier
# e-mail de <entité> », dans la langue gardée du visiteur, sans rien d'autre ; tout autre 410 reste inchangé.
RSpec.describe "Lien visiteur remplacé par un e-mail plus récent", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:participation) do
    with_tenant(acme) do
      type = VisitorType.install_defaults!.find { |t| t.key == "visitor" }
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: 3.days.from_now, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, locale: "de",
                             visitor: create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@radium.example"))
    end
  end

  def cancel_token(mail)
    url = mail.html_part.decoded.scan(%r{https?://[^\s"<>)]+}).map { |u| CGI.unescapeHTML(u) }.find { |u| URI(u).path.start_with?("/visit/") && !u.include?("wallet") }
    URI(url).path.delete_prefix("/visit/")
  end

  def mail(action) = with_tenant(acme) { I18n.with_locale(:de) { VisitorMailer.with(visit_visitor: participation).public_send(action).message } }

  it "invitation puis rappel : l'ancien lien dit « remplacé » en allemand, avec le nom de l'entité seulement" do
    old_token = cancel_token(mail(:invitation))
    new_token = cancel_token(mail(:reminder))
    expect(old_token).not_to eq(new_token)
    get "/visit/#{old_token}"
    expect(response).to have_http_status(:gone)
    expect(response.body).to include("Dieser Link wurde ersetzt", "Acme SA")
    expect(response.body).not_to include("Meitner", "Lise", "David Favre", "abgelaufen")
    expect(response.headers["Content-Security-Policy"]).to be_present
    get "/visit/#{old_token}", headers: { "Accept" => "*/*" } # navigateur ou aperçu qui accepte tout
    expect(response.body).to include("Dieser Link wurde ersetzt")
    get "/visit/#{new_token}"
    expect(response).to have_http_status(:ok)
  end

  it "un lien expiré ou révoqué pour une autre raison, et un jeton inconnu, gardent la page habituelle" do
    token = cancel_token(mail(:invitation))
    link = with_tenant(acme) { VisitLink.order(:id).last }
    with_tenant(acme) { link.update_columns(expires_at: 1.minute.ago) } # rubocop:disable Rails/SkipsModelValidations
    get "/visit/#{token}"
    expect([ response.status, response.body.include?("ersetzt") || response.body.include?("remplacé") ]).to eq([ 410, false ])
    with_tenant(acme) { VisitLink.revoke_for!(participation.visit) } # annulation de la visite : pas un remplacement
    get "/visit/#{cancel_token(mail(:invitation))}"
    get "/visit/inconnu"
    expect([ response.status, response.body.include?("remplacé") ]).to eq([ 410, false ])
  end
end
