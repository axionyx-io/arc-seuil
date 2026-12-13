# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-03 (devoir d'information nLPD/RGPD ; contrôle qualité du 28/11, Axionyx 20h28), SECU-04,
# SECU-09. Page publique du texte de confidentialité d'une entité, que l'invitation du visiteur pré-annoncé cite par
# guest_privacy_url(tenant, locale:) : adressée par l'identifiant public UUID de l'entité (jamais l'id ni le slug), sans
# jeton, sans session ni donnée personnelle, non indexée ; chaque entité n'y montre que SON texte ; inconnue ou inactive :
# 404 qui ne dit rien ; FR, DE, EN par ?locale= (repli : langue par défaut de l'entité, puis texte par défaut).
RSpec.describe "Page publique de confidentialité d'une entité (RGPD-03)" do
  let(:acme) do
    create(:tenant, :acme, locales: %w[fr de], default_locale: "fr",
                           privacy_text: { "fr" => "Acme : vos données de visite.", "de" => "Acme: Ihre Besuchsdaten." })
  end
  let(:globex) { create(:tenant, :globex, locales: %w[fr en], privacy_text: { "fr" => "Globex : 30 jours.", "en" => "Globex: 30 days." }) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  # Une visite d'Acme avec un visiteur nommé : aucune de ces données ne doit paraître sur la page publique.
  before do
    with_tenant(acme) do
      visit = create(:visit, site: hall, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@example.test"))
    end
    publish! # la page montre la version PUBLIÉE (g2 : sans publication, le texte par défaut du produit)
  end

  def publish! = [ acme, globex ].each { |tenant| KioskPublication.publish!(hall.site_tenant_for(tenant), author: nil) }

  it "sert le texte de l'entité dans la langue demandée, sans jeton, session ni donnée personnelle, non indexé" do
    get "/visit/privacy/#{acme.public_id}", params: { locale: "de" }
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect([ page.at_css("[data-testid=privacy-text]").text, page.at_css("h1").text, page.at_css("html")["lang"],
             page.at_css("meta[name=robots]")["content"] ]).to eq([ "Acme: Ihre Besuchsdaten.", "Datenschutz — Acme SA", "de", "noindex,nofollow" ])
    expect(response.headers).to include("X-Robots-Tag" => "noindex, nofollow", "Cache-Control" => "no-store", "Referrer-Policy" => "no-referrer")
    expect([ response.headers["Set-Cookie"].to_s.include?("_session"), page.at_css("meta[name=csrf-token]") ]).to eq([ false, nil ])
    expect(response.body).not_to include("Globex", "Curie", "Marie", "marie@example", "David Favre", hall.public_id)
    expect(response.body).not_to include(acme.id.to_s.then { |id| "/privacy/#{id}\"" })
    expect(response.body).not_to match(/<[^>]+\sstyle=/) # CSP : aucun style en ligne
  end

  it "donne à chaque entité SON texte, même sur un accueil partagé" do
    get guest_privacy_path(globex)
    expect(Nokogiri::HTML(response.body).at_css("[data-testid=privacy-text]").text).to eq("Globex : 30 jours.")
    expect(response.body).not_to include("Acme")
    get guest_privacy_path(globex, locale: "en")
    expect(Nokogiri::HTML(response.body).at_css("[data-testid=privacy-text]").text).to eq("Globex: 30 days.")
    get guest_privacy_path(acme, locale: "fr")
    expect(Nokogiri::HTML(response.body).at_css("[data-testid=privacy-text]").text).to eq("Acme : vos données de visite.")
    expect(response.body).not_to include("Globex")
  end

  it "se replie sur la langue par défaut de l'entité, puis sur le texte par défaut dans la langue demandée" do
    get guest_privacy_path(acme, locale: "en") # Acme n'a pas de texte anglais
    page = Nokogiri::HTML(response.body)
    expect([ page.at_css("h1").text, page.at_css("[data-testid=privacy-text]").text ]).to eq([ "Privacy — Acme SA", "Acme : vos données de visite." ])
    acme.update!(privacy_text: nil)
    publish!
    get guest_privacy_path(acme, locale: "en")
    expect(Nokogiri::HTML(response.body).at_css("[data-testid=privacy-text]").text).to start_with("Acme SA records your visit")
  end

  it "répond 404 sans rien dire pour une entité inconnue, inactive, ou désignée par son id ou son slug" do
    inactive = create(:tenant, name: "Initech SA", slug: "initech", active: false)
    [ SecureRandom.uuid_v7, inactive.public_id, acme.id.to_s, "acme", "' OR 1=1 --" ].each do |id|
      get "/visit/privacy/#{CGI.escape(id)}"
      expect(response).to have_http_status(:not_found), id
      expect(response.body).not_to include("Acme", "Initech")
      expect(response.body).not_to include(id) unless id.match?(/\A\d+\z/) # page statique : un nombre court y figure
      expect(response.body).to eq(Rails.public_path.join("404.html").read) # la même page, quelle que soit la demande
    end
    get "/visit/privacy/#{SecureRandom.uuid_v7}", headers: { "Accept" => "application/json" }
    expect([ response.status, response.parsed_body ]).to eq([ 404, { "error" => "not_found" } ])
  end

  it "fournit l'adresse absolue que l'invitation cite (guest_privacy_url), sans jeton ni identifiant séquentiel" do
    url = Rails.application.routes.url_helpers.guest_privacy_url(acme, locale: "de", host: "seuil.example", protocol: "https")
    expect(url).to eq("https://seuil.example/visit/privacy/#{acme.public_id}?locale=de")
  end

  it "limite le débit avec les autres pages /visit/ (60 par minute et par adresse)", :frozen_clock do
    statuses = Array.new(61) do
      get guest_privacy_path(acme)
      response.status
    end
    expect([ statuses.first(60).uniq, statuses.last ]).to eq([ [ 200 ], 429 ])
  end

  # Décision d'Axionyx du 02/12 22h09 (V2 points 15 et 18) : la page montre la confidentialité PUBLIÉE ; modifier sans
  # publier ne la change pas.
  it "montre la version publiée du site désigné (sinon du site principal) ; modifier sans publier ne la change pas" do # rubocop:disable RSpec/MultipleExpectations -- un seul geste
    text = -> { Nokogiri::HTML(response.body).at_css("[data-testid=privacy-text]").text }
    KioskPublication.publish!(hall.site_tenant_for(acme), author: nil)
    acme.update!(privacy_text: { "fr" => "BROUILLON non publié" })
    get guest_privacy_path(acme, site: hall.public_id, locale: "fr")
    expect(text.call).to eq("Acme : vos données de visite.")
    expect(Nokogiri::HTML(response.body).css("[data-testid=language-links] a").map { |a| a["href"] }).to all(include("site=#{hall.public_id}&locale="))
    get guest_privacy_path(acme, locale: "fr") # sans site : site principal de l'entité
    expect(text.call).to eq("Acme : vos données de visite.")
    KioskPublication.publish!(hall.site_tenant_for(acme), author: nil)
    get guest_privacy_path(acme, site: hall.public_id, locale: "fr")
    expect(text.call).to eq("BROUILLON non publié")
  end

  it "répond 404 pour un site inconnu ou qui n'est pas celui de l'entité" do
    other = create(:site, name: "Ailleurs", tenants: [ globex ])
    [ SecureRandom.uuid_v7, other.public_id ].each do |site|
      get guest_privacy_path(acme, site: site)
      expect(response).to have_http_status(:not_found)
    end
  end

  # Revue de 09c653d7, g2 : un site qui n'a jamais publié, ou une entité sans site,
  # montre le texte par défaut du produit, jamais le brouillon de l'entité.
  it "sans publication du site (ou sans site), le texte par défaut du produit, jamais un brouillon" do
    text = -> { Nokogiri::HTML(response.body).at_css("[data-testid=privacy-text]").text }
    alone = create(:tenant, name: "Initech SA", slug: "initech", privacy_text: { "fr" => "BROUILLON Initech" })
    site = create(:site, name: "Initech — siège", tenants: [ alone ])
    get guest_privacy_path(alone, locale: "fr")
    expect(text.call).to start_with("Initech SA enregistre votre visite")
    expect(response.body).not_to include("BROUILLON")
    get guest_privacy_path(alone, site: site.public_id, locale: "fr")
    expect(response.body).not_to include("BROUILLON")
    homeless = create(:tenant, name: "Umbrella SA", slug: "umbrella", privacy_text: { "fr" => "BROUILLON Umbrella" })
    get guest_privacy_path(homeless, locale: "fr")
    expect([ response.status, response.body.include?("BROUILLON") ]).to eq([ 200, false ])
    KioskPublication.publish!(site.site_tenant_for(alone), author: nil)
    get guest_privacy_path(alone, locale: "fr")
    expect(text.call).to eq("BROUILLON Initech") # publié : c'est désormais le texte en vigueur
  end
end
