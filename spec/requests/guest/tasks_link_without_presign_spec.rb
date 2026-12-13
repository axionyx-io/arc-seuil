# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-11, VIS-05, V2-7, décision 2 d'Axionyx (19h50, M2 du contrôle du code).
# La liste de tâches se confirme par lien (VIS-11) même quand l'entité coupe la signature à l'avance : le lien est émis
# pour les tâches seules, l'e-mail le dit (« confirmez votre liste de tâches », jamais « signez le règlement »), la page
# ne propose aucun règlement et signer par ce lien est refusé. Seule l'installation interne coupe aussi ce lien
# (contradiction écrite : VIS-11 par lien n'existe pas en installation interne).
RSpec.describe "Tâches par lien sans signature à l'avance (VIS-11, M2)", :roles do
  let(:acme) { create(:tenant, :acme, policy_presign: false) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:contractor) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "contractor") } }
  let(:visit) { with_tenant(acme) { create(:visit, site: hall, visitor_type: contractor, scheduled_at: 2.days.from_now) } }
  let(:participation) do
    with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Paul", last_name: "Ouvrier", email: "p@ex.ch")) }
  end
  let!(:safety) { with_tenant(acme) { create(:policy, kind: "safety", version: 1, active: true, body_i18n: { "fr" => "Casque" }) } }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }

  # Participation relue : l'entité (réglages) telle qu'en base au moment de l'envoi.
  def invitation = with_tenant(acme) { VisitorMailer.with(visit_visitor: VisitVisitor.find(participation.id)).invitation.message }

  def sign_link(mail)
    text = mail.text_part.decoded
    url = text[/#{Regexp.escape("confirmez votre liste de tâches")}.*?\n(\S+)/m, 1]
    url && URI(url).path.delete_prefix("/visit/")
  end

  it "émet le lien pour les tâches seules : e-mail « tâches », page sans règlement, tâches confirmées, signature refusée" do
    mail = invitation
    expect(mail.text_part.decoded).not_to include("Gagnez du temps")
    expect(mail.html_part.decoded).to include("Confirmer mes tâches")
    token = sign_link(mail)
    expect(token).to be_present
    get "/visit/#{token}"
    expect(response).to have_http_status(:ok)
    context = JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])
    expect([ context["policies"], context["tasks"].pluck("id") ]).to eq([ [], %w[t0 t1] ])
    post "/visit/#{token}/signatures", params: { signature: png, policies: [ { id: safety.public_id, version: 1 } ] }
    expect(response).to have_http_status(:gone)
    post "/visit/#{token}/tasks", params: { tasks: %w[t0 t1] }
    expect(response.parsed_body).to include("missing_required" => 0)
    expect(with_tenant(acme) { [ Signature.count, visit.tasks.pluck(:confirmed_via) ] }).to eq([ 0, %w[link link] ])
  end

  it "installation interne : aucun lien de tâches, l'ancien répond comme expiré ; les tâches se confirment au kiosque" do
    token = sign_link(invitation)
    acme.update!(internal_install: true)
    expect(invitation.text_part.decoded).not_to include("tâches", "/visit/")
    get "/visit/#{token}"
    expect(response).to have_http_status(:gone)
  end
end
