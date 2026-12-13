# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 points 17 et 18 (contrat des parts, contrat du jumeau et de la publication §3, décision d'Axionyx du
# 02/12 23h03) : la part « texts » a une lecture PURE du brouillon (preview, appelée par le Studio et la tablette
# jumelle) et une écriture (freeze!, appelée seulement par publish!). Afficher le Studio trois fois ne crée aucune ligne ;
# pour un brouillon inchangé, preview rend exactement le JSON figé.
RSpec.describe TextsPart do
  let(:acme) { create(:tenant, :acme, privacy_text: { "fr" => "Données gardées 30 jours." }) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }

  before do
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "internal", version: 1, active: true, body_i18n: { "fr" => "Casque" })
      site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue" } })
      VisitorType.find_by!(key: "contractor").safety_video.attach(io: StringIO.new("video"), filename: "consignes.mp4", content_type: "video/mp4")
    end
  end

  def rows = ActiveRecord::Base.connection.tables.sort.index_with { |t| ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM `#{t}`").to_i }

  it "3 affichages (preview) = 0 ligne créée dans aucune table, et toujours le même JSON" do
    before = rows
    previews = Array.new(3) { with_tenant(acme) { described_class.preview(site_tenant) } }
    expect(rows).to eq(before)
    expect(previews.uniq.size).to eq(1)
    expect(JSON.parse(previews.first.to_json)).to eq(previews.first) # JSON pur, aucune donnée hors JSON
  end

  it "brouillon inchangé : preview rend exactement la part que publish! fige" do
    release = KioskPublication.publish!(site_tenant, author: nil)
    expect(with_tenant(acme) { described_class.preview(site_tenant) }).to eq(release.snapshot.dig("parts", "texts"))
    expect(with_tenant(acme) { described_class.freeze!(site_tenant) }).to eq(release.snapshot.dig("parts", "texts"))
  end

  it "brouillon modifié : preview le montre, la version publiée ne change pas" do
    release = KioskPublication.publish!(site_tenant, author: nil)
    with_tenant(acme) { site_tenant.update_settings!("texts" => { "welcome" => { "fr" => "Bonjour" } }) }
    preview = with_tenant(acme) { described_class.preview(site_tenant) }
    expect([ preview.dig("site", "welcome", "fr"), release.reload.snapshot.dig("parts", "texts", "site", "welcome", "fr") ]).to eq(%w[Bonjour Bienvenue])
  end
end
