# frozen_string_literal: true

require "rails_helper"

# ADM-13 : textes des e-mails par entité et par langue ; variables en liste blanche, valeurs échappées après le rendu ;
# pièces jointes facultatives de l'invitation ; jamais le texte d'Acme dans un e-mail de Globex ; NOT-04 inchangé.
RSpec.describe "Modèles d'e-mails (ADM-13)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before { map_groups!(acme) }

  def upsert(attributes)
    put "/app/admin/email_templates", params: { email_template: { template: "visitor_mailer.invitation", locale: "fr" }.merge(attributes) }, as: :json
  end

  def invitation_for(tenant, last_name: "Curie")
    with_tenant(tenant) do
      visit = create(:visit, site: hall, scheduled_at: 2.days.from_now, host_user: create(:user, name: "David Favre"))
      participation = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: last_name, email: "m@ex.ch"))
      I18n.with_locale(:fr) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    end
  end

  it "personnalise objet, introduction et conclusion avec des variables, pour l'entité seulement" do
    sign_in("b.keller")
    upsert(subject: "Bienvenue {{visitor.first_name}} chez {{tenant.name}}", intro: "Bonjour **{{visitor.name}}**, votre hôte est {{host.name}}.",
           outro: "Parking visiteurs au niveau -1.")
    expect(response).to have_http_status(:ok)
    mail = invitation_for(acme)
    expect(mail.subject).to eq("Bienvenue Marie chez Acme SA")
    expect(mail.html_part.decoded).to include("<strong>Marie Curie</strong>", "votre hôte est David Favre", "Parking visiteurs")
    # Partie texte : Markdown rendu en texte brut, sans astérisques.
    expect(mail.text_part.decoded).to include("Bonjour Marie Curie, votre hôte", "Parking visiteurs")
    other = invitation_for(globex)
    expect(other.subject).not_to include("Bienvenue")
    expect(other.html_part.decoded).not_to include("Parking visiteurs")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("email_template.updated")
  end

  it "refuse une variable inconnue et neutralise le balisage, y compris dans une valeur de variable" do
    sign_in("b.keller")
    upsert(intro: "Votre code : {{visitor.email}}")
    expect(response).to have_http_status(:unprocessable_content)
    upsert(intro: "<script>alert(1)</script> [lien](javascript:alert(1)) {{visitor.name}}")
    html = invitation_for(acme, last_name: "[piège](https://evil.example) <b>gras</b>").html_part.decoded
    expect(html).not_to include("<script", "href=\"javascript", "href=\"https://evil", "<b>gras</b>") # texte littéral seulement
    expect(html).to include("&lt;b&gt;gras&lt;/b&gt;")
  end

  it "rend facultatifs les plans et règlements à lire de l'invitation ; revient au texte par défaut" do
    sign_in("b.keller")
    with_tenant(acme) { create(:policy, kind: "internal", active: true) }
    hall.site_tenant_for(acme).update_settings!(policy_kinds: %w[internal])
    expect(invitation_for(acme).attachments.map(&:mime_type)).to include("application/pdf")
    upsert(attach_policies: false, intro: "Sans pièce jointe")
    expect(invitation_for(acme).attachments.map(&:mime_type)).not_to include("application/pdf")
    delete "/app/admin/email_templates", params: { template: "visitor_mailer.invitation", locale: "fr" }, as: :json
    expect(response).to have_http_status(:no_content)
    expect(invitation_for(acme).attachments.map(&:mime_type)).to include("application/pdf")
  end

  it "prévisualise sans enregistrer, et réserve l'écran à l'administrateur" do
    sign_in("b.keller")
    post "/app/admin/email_templates/preview", params: { email_template: { template: "host_mailer.visitor_arrived", locale: "fr",
                                                                           subject: "{{visitor.name}} est arrivé·e" } }, as: :json
    expect(response.parsed_body).to include("subject" => "Camille Exempla est arrivé·e") # même exemple que les blocs (EmailSample)
    expect(with_tenant(acme) { EmailTemplate.count }).to eq(0)
    delete "/app/session"
    sign_in("a.martin")
    get "/app/admin/email_templates", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  # V2 point 15 / contrôle G10 du 02/12 (1) et (5) : le corps entier s'enregistre depuis l'écran et part à l'envoi ;
  # chaque e-mail propose ses propres données et ses blocs obligatoires.
  it "enregistre un corps riche (blocs obligatoires compris) et l'envoie ; refuse un corps sans bloc obligatoire" do # rubocop:disable RSpec/MultipleExpectations -- lecture, enregistrement, envoi, aperçu et refus du même corps
    sign_in("b.keller")
    get "/app/admin/email_templates", as: :json
    state = response.parsed_body
    expect(state["templates"].size).to eq(22)
    expect(state.dig("variables_by_template", "parcel_mailer.parcel_received")).to include("recipient.name")
    expect(state.dig("variables_by_template", "security_mailer.watchlist_alert")).to eq([ "tenant.name" ])
    expect(state.dig("blocks", "visitor_mailer.invitation")).to eq(%w[visit_details arrival_qr visit_links])
    doc = state.dig("defaults", "visitor_mailer.invitation", "fr")
    expect(doc["content"].map { |n| n["type"] }).to eq(%w[paragraph smartBlock smartBlock smartBlock])

    doc["content"].insert(1, { "type" => "paragraph", "content" => [ { "type" => "text", "text" => "Parking P2 réservé", "marks" => [ { "type" => "bold" } ] } ] })
    upsert(body_doc: doc)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("item", "body_doc", "content", 1, "content", 0, "text")).to eq("Parking P2 réservé")
    mail = invitation_for(acme)
    expect(mail.html_part.decoded).to include("<strong>Parking P2 réservé</strong>", "Marie Curie")
    expect(mail.attachments.map(&:filename)).to include("qr.png")

    post "/app/admin/email_templates/preview", params: { email_template: { template: "visitor_mailer.invitation", locale: "fr", body_doc: doc } }, as: :json
    expect(response.parsed_body["body"]).to include("Parking P2 réservé", "vous attend") # le bloc rendu, plus son nom

    doc["content"].reject! { |n| n.dig("attrs", "kind") == "arrival_qr" }
    upsert(body_doc: doc)
    expect(response).to have_http_status(:unprocessable_content)
    # Phrase du corps portée par son champ (lot après livraison 09/12, revue eb-m1) ; details = les autres phrases.
    expect(response.parsed_body["fields"]).to contain_exactly(hash_including("field" => "body", "locale" => "fr",
                                                                             "message" => include("QR d'arrivée")))
    expect(response.parsed_body["details"]).to eq([])
  end

  # Contrôle G10 du 02/12 18h15 (mineur) : l'aperçu montre les blocs obligatoires par leur VRAI rendu (mêmes partiels que
  # l'e-mail envoyé, données d'exemple), jamais leur seul nom ; rien n'est gardé en base ; les 22 e-mails.
  it "aperçu : blocs rendus comme à l'envoi (QR en image, liens, détails), sur des données d'exemple jamais gardées" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations -- les 22 e-mails et le contrôle de la base
    hall
    with_tenant(acme) { create(:visitor_type) }
    sign_in("b.keller")
    counts = -> { with_tenant(acme) { [ Visit.count, Visitor.count, CheckIn.count, Parcel.count, ScheduledExport.count ] } }
    before = counts.call
    EmailTemplate::EDITABLE.each do |template|
      doc = with_tenant(acme) { EmailTemplate.default_doc(template, "fr", intro: nil, outro: nil).to_h }
      post "/app/admin/email_templates/preview", params: { email_template: { template: template, locale: "fr", body_doc: doc } }, as: :json
      expect(response).to have_http_status(:ok), "#{template} : #{response.status} #{response.body[0, 300]}"
      body = response.parsed_body["body"]
      EmailTemplate.blocks_for(template).each do |kind|
        label = I18n.t("app.email_templates.blocks.#{kind}", locale: :fr)
        expect(body).not_to match(%r{rt-smart-block[^>]*>\s*#{Regexp.escape(ERB::Util.html_escape(label))}\s*</div>}), "#{template} : #{kind} montré par son nom"
      end
    end
    post "/app/admin/email_templates/preview", params: { email_template: { template: "visitor_mailer.invitation", locale: "fr",
                                                                           body_doc: with_tenant(acme) { EmailTemplate.default_doc("visitor_mailer.invitation", "fr", intro: nil, outro: nil).to_h } } }, as: :json
    body = response.parsed_body["body"]
    expect(body).to include("Camille Exempla", "Hall commun", "/visit/")
    expect(body).to match(%r{<img[^>]+src="data:image/png;base64,})
    expect(counts.call).to eq(before)
  end
end
