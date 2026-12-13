# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-09, ADM-13, KIO-02, §10.1-07.
# (relecture du guide du 29/11, p. 146) : la page « Lien expiré » du lien visiteur n'avait ni logo
# ni lien de retour. Elle est dans la coque publique : marque d'Arc Seuil (le jeton n'est plus valable, l'entité n'est pas
# connue et n'est jamais devinée), bandeau « Démonstration » sur l'instance de démonstration comme les autres pages
# publiques, et un lien « Retour » explicite, traduit en FR, DE et EN.
RSpec.describe "Lien visiteur expiré : coque publique, marque et lien de retour" do
  def page_html = Nokogiri::HTML(response.body)

  { "fr" => "Retour à l'accueil", "de" => "Zur Startseite", "en" => "Back to home" }.each do |locale, back|
    it "en #{locale} : marque d'Arc Seuil, lien « #{back} », statut 410" do
      get "/visit/lien-invalide", params: { locale: locale }
      expect(response).to have_http_status(:gone)
      html = page_html
      expect(html.at_css("main.guest-expired .guest-brand")&.text&.strip).to eq("Arc Seuil")
      expect(html.at_css("main.guest-expired .guest-brand img[src='/icon.svg'][alt='']")).to be_present
      link = html.at_css("main.guest-expired a.guest-back[data-testid='guest-back']")
      expect(link&.text&.strip).to eq(back)
      expect(link["href"]).to eq("/")
    end
  end

  it "montre le bandeau de démonstration sur l'instance de démonstration, jamais ailleurs" do
    get "/visit/lien-invalide"
    expect(page_html.at_css("[data-testid='demo-banner']")).to be_nil
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    get "/visit/lien-invalide"
    expect(page_html.at_css("body.guest > [data-testid='demo-banner']")).to be_present
    expect(page_html.at_css("main.guest-expired a.guest-back")).to be_present
  end
end
