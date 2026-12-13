# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-01, ADM-06, KIO-01 (refonte visuelle 27/11, point 23 : une entité se paramètre comme un client
# le ferait, par l'écran « Entité » du back-office). Trous du produit relevés en paramétrant l'entité de démonstration
# pour une présentation : le NOM affiché de l'entité et ses COULEURS (écran de bienvenue du kiosque aux couleurs de
# l'entité, lien visiteur, carte Wallet) n'étaient modifiables que par la console. L'identifiant technique (slug) reste
# hors de l'écran.
RSpec.describe "Back-office : nom et couleurs de l'entité (ADM-01, ADM-06, KIO-01)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:acme_hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def audit_events = with_tenant(acme) { AuditEvent.where(action: "tenant.updated").to_a }

  it "montre le nom et les couleurs de l'entité, et les modifie sans toucher l'identifiant ni l'autre entité" do
    sign_in("b.keller")
    get "/app/admin/tenant"
    expect(response.parsed_body["tenant"]).to include("name" => "Acme SA", "colors" => { "primary" => "#123456" })
    expect(response.parsed_body["tenant"]).not_to have_key("slug")

    patch "/app/admin/tenant", params: { tenant: { name: "Acme Horlogerie SA", colors: { primary: "#1A8073", accent: "#5B3F8C" } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["tenant"]).to include("name" => "Acme Horlogerie SA", "colors" => { "primary" => "#1a8073", "accent" => "#5b3f8c" })
    expect([ acme.reload.name, acme.slug, acme.colors ]).to eq([ "Acme Horlogerie SA", "acme", { "primary" => "#1a8073", "accent" => "#5b3f8c" } ])
    expect([ globex.reload.name, globex.colors ]).to eq([ "Globex SA", { "primary" => "#123456" } ])
    expect(JSON.parse(audit_events.last.after)["fields"]).to include("name", "colors")
  end

  it "applique les couleurs de l'entité à l'écran de bienvenue d'un site sans couleur propre (KIO-01)" do
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { colors: { primary: "#1a8073" } } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(acme_hq.site_tenant_for(acme.reload).theme[:colors]).to include("primary" => "#1a8073")
  end

  # Jugé sur le texte réellement affiché (kiosk_theme_ink_spec) : refus simulé par un contraste sous 4,5:1.
  it "refuse une couleur sans contraste AA avec le texte du bandeau, en le disant, sans rien enregistrer" do
    allow(ColorContrast).to receive(:readable_ratio).and_return(3.87)
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { name: "Autre nom", colors: { primary: "#1e9183" } } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"].join).to include("contraste 3.87:1", "4.5:1")
    expect([ acme.reload.name, acme.colors ]).to eq([ "Acme SA", { "primary" => "#123456" } ])
  end

  it "refuse un nom vide, trop long ou sur plusieurs lignes, et une couleur qui n'en est pas une" do
    sign_in("b.keller")
    [ { name: "" }, { name: "A" * 121 }, { name: "Acme\r\nBcc: x@y.example" }, { colors: { primary: "rouge" } },
      { colors: { texte: "#000000" } } ].each do |change|
      patch "/app/admin/tenant", params: { tenant: change }, as: :json
      expect(response).to have_http_status(:unprocessable_content), change.inspect
    end
    expect([ acme.reload.name, acme.colors ]).to eq([ "Acme SA", { "primary" => "#123456" } ])
  end

  it "laisse une couleur existante non conforme tant qu'on ne la change pas (réglage ancien jamais bloquant)" do
    acme.update_columns(colors: { "primary" => "#0b5a73", "accent" => "#e8a33d" }) # rubocop:disable Rails/SkipsModelValidations
    sign_in("b.keller")
    patch "/app/admin/tenant", params: { tenant: { default_locale: "de" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(acme.reload.default_locale).to eq("de")
  end

  # Revue de sécurité du 27/11 (L2) : sur un hall partagé, une entité qui prendrait le nom d'une autre ferait choisir aux
  # visiteurs la mauvaise entité (leurs données iraient chez elle). Un nom déjà porté par une autre entité est refusé
  # (casse et espaces ignorés), et le journal garde l'ancien et le nouveau nom (un nom d'entité n'est pas une donnée
  # personnelle).
  it "refuse le nom d'une autre entité et journalise l'ancien et le nouveau nom" do
    globex
    sign_in("b.keller")
    [ "Globex SA", "globex sa", " Globex  SA " ].each do |name|
      patch "/app/admin/tenant", params: { tenant: { name: name } }, as: :json
      expect(response).to have_http_status(:unprocessable_content), name
    end
    expect(acme.reload.name).to eq("Acme SA")
    patch "/app/admin/tenant", params: { tenant: { name: "Acme Horlogerie SA" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(JSON.parse(audit_events.last.after)).to include("name" => { "from" => "Acme SA", "to" => "Acme Horlogerie SA" })
  end

  it "est refusé à la réception (pas de settings.manage), sans effet" do
    sign_in("a.martin")
    patch "/app/admin/tenant", params: { tenant: { name: "Piraté", colors: { primary: "#000000" } } }, as: :json
    expect(response).to have_http_status(:forbidden)
    expect([ acme.reload.name, acme.colors ]).to eq([ "Acme SA", { "primary" => "#123456" } ])
  end
end
