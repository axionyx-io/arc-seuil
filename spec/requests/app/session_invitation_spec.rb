# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-03, SECU-03, INT-09, §7.5 (refonte visuelle du 27/11 ; Axionyx : « Veuillez vous connecter. en
# haut en rouge c'est moche et c'est pas du tout UI/UX »). Une première arrivée sur la démo (https://…/ → /app → connexion)
# n'affiche AUCUNE alerte : se connecter n'est pas une erreur. Une session expirée affiche UN message d'information, dans
# la carte de connexion, jamais une bande d'alerte pleine largeur. La connexion unique dit que le second facteur est
# demandé par le fournisseur de connexion (exigence du brief du 27/11, ligne 16 de l'audit neutre).
RSpec.describe "Invitation à se connecter (refonte visuelle du 27/11)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def login_page_after(path)
    get path
    follow_redirect! while response.redirect?
    Nokogiri::HTML(response.body)
  end

  it "première arrivée par la racine : aucune alerte, aucun message, une seule carte" do
    html = login_page_after("/")
    expect(html.css(".flash, [role='alert']")).to be_empty
    expect(html.text).not_to include("Veuillez vous connecter")
    expect(html.css("main.auth").size).to eq(1)
  end

  it "session expirée : un seul message d'information, dans la carte, jamais en alerte" do
    sign_in("a.martin")
    Session.update_all(expires_at: 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations
    html = login_page_after("/app")
    expect(html.css("body > .flash, .flash--alert, [role='alert']")).to be_empty
    messages = html.css("main.auth .auth-message")
    expect(messages.map { |m| [ m["class"].include?("auth-message--info"), m.text.strip ] })
      .to eq([ [ true, I18n.t("app.sessions.expired", locale: :fr) ] ])
  end

  it "connexion unique : le second facteur est celui du fournisseur, et le champ d'adresse n'a pas de largeur fixée" do
    resolve_idp_publicly!
    configure_oidc!(acme, FakeOidc::Idp.new(name: "acme").stub!)
    html = login_page_after("/app/session/new")
    expect(html.at_css("[data-testid='sso-lead']")&.text).to include(I18n.t("app.sessions.sso.lead", locale: :fr))
    expect(I18n.t("app.sessions.sso.lead", locale: :fr)).to match(/second facteur|double authentification/i)
    expect(html.at_css("input#email")["size"]).to be_nil
  end
end
