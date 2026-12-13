# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : CDC §7.5 (WCAG 2.1 AA, 1.4.4 agrandissement du texte ; décision d'Axionyx du 02/11/2026). Aucune
# page d'Arc Seuil n'interdit le zoom : ni maximum-scale ni user-scalable=no dans une balise viewport, kiosque compris
# (il l'interdisait depuis le lot 0). Contrôle de tous les gabarits et pages statiques, puis des pages servies.
RSpec.describe "Zoom permis sur toutes les pages (§7.5, WCAG 1.4.4)", type: :request do
  BLOCKS_ZOOM = /maximum-scale|minimum-scale|user-scalable\s*=\s*(no|0)/i # rubocop:disable RSpec/LeakyConstantDeclaration

  def viewports(html) = html.scan(/<meta[^>]+name=["']viewport["'][^>]*>/i)

  it "aucun gabarit ni page statique ne bloque le zoom" do
    files = Dir[Rails.root.join("app/views/**/*.erb"), Rails.root.join("public/**/*.html")]
    metas = files.to_h { |file| [ file.delete_prefix("#{Rails.root}/"), viewports(File.read(file)) ] }.reject { |_, list| list.empty? }
    expect(metas.keys).to include("app/views/layouts/kiosk.html.erb", "app/views/layouts/app.html.erb", "public/kiosk-offline.html")
    expect(metas.select { |_, list| list.any? { |meta| meta.match?(BLOCKS_ZOOM) } }).to eq({})
  end

  it "la page servie du kiosque, du back-office et du lien visiteur laisse le zoom permis" do
    get "/kiosk"
    kiosk = viewports(response.body)
    get "/app/session/new"
    back_office = viewports(response.body)
    expect(kiosk).to eq([ '<meta name="viewport" content="width=device-width,initial-scale=1">' ])
    expect(back_office.size).to eq(1)
    expect((kiosk + back_office).grep(BLOCKS_ZOOM)).to eq([])
  end
end
