# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Étiquette visiteur (REC-07) : format du site, contenu minimal, QR de sortie lié à l'entité (ferme l'écart KIO-07).
RSpec.describe LabelPdf, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      host = create(:user, name: "David Favre")
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", company: "Atome SA", email: "lise@atome.example",
                                 phone: "+41 21 555 00 00")
      create(:check_in, visit: create(:visit, site: site, host_user: host, purpose: "Audit confidentiel"), visitor: visitor, site: site)
    end
  end

  def text(pdf) = PDF::Reader.new(StringIO.new(pdf)).pages.map(&:text).join(" ")

  it "rend une étiquette de 62 × 100 mm par défaut avec nom, entreprise, hôte et date, rien d'autre" do
    pdf = with_tenant(acme) { described_class.new(check_in).render }
    page = PDF::Reader.new(StringIO.new(pdf)).pages.first
    expect(page.attributes[:MediaBox].map { |pt| (pt / LabelPdf::MM).round }).to eq([ 0, 0, 62, 100 ])
    content = text(pdf)
    expect(content).to include("Lise Meitner", "Atome SA", "David Favre", "Acme SA")
    expect(content).not_to include("lise@atome.example", "555", "Audit confidentiel")
  end

  it "suit le format réglé pour le site" do
    site.site_tenant_for(acme).update_settings!(label_width_mm: 54, label_height_mm: 101)
    pdf = with_tenant(acme) { described_class.new(check_in.reload).render }
    box = PDF::Reader.new(StringIO.new(pdf)).pages.first.attributes[:MediaBox]
    expect(box.last(2).map { |pt| (pt / LabelPdf::MM).round }).to eq([ 54, 101 ])
  end

  it "imprime un QR de sortie valable pour ce passage sous son entité seulement (finalité :departure)" do
    tokens = []
    allow(QrImage).to receive(:png).and_wrap_original { |original, token, **opts| tokens << token && original.call(token, **opts) }
    with_tenant(acme) { described_class.new(check_in).render }
    payload = QrToken.verify!(tokens.first, :departure)
    expect([ payload.public_id, payload.tenant_public_id ]).to eq([ check_in.public_id, acme.public_id ])
    expect { QrToken.verify!(tokens.first, :arrival) }.to raise_error(QrToken::Rejected)
  end

  it "tient toujours sur une seule page et omet le QR sur un support trop petit pour qu'il reste lisible" do
    site.site_tenant_for(acme).update_settings!(label_width_mm: 30, label_height_mm: 30)
    allow(QrImage).to receive(:png).and_call_original
    pdf = with_tenant(acme) { described_class.new(check_in.reload).render }
    expect(PDF::Reader.new(StringIO.new(pdf)).page_count).to eq(1)
    expect(QrImage).not_to have_received(:png)
    site.site_tenant_for(acme).update_settings!(label_width_mm: 62, label_height_mm: 100)
    expect(PDF::Reader.new(StringIO.new(with_tenant(acme) { described_class.new(check_in.reload).render })).page_count).to eq(1)
  end

  # G5 Axionyx de 55fa3955 : la zone de silence de 4 modules (QrImage::QUIET_ZONE) ne rétrécit pas le QR de
  # l'étiquette imprimée ; l'image garde 2 modules de marge, donc la taille de module d'avant, octet pour octet.
  it "garde au QR de l'étiquette la taille de module d'avant la zone de silence de 4 modules" do
    allow(QrImage).to receive(:png).and_call_original
    with_tenant(acme) { described_class.new(check_in).render }
    expect(QrImage).to have_received(:png).with(anything, size: 400, quiet_zone: 2)
    before = RQRCode::QRCode.new("jeton", level: :m).as_png(size: 400, border_modules: 2).to_s
    expect(QrImage.png("jeton", size: 400, quiet_zone: LabelPdf::LABEL_QUIET_ZONE)).to eq(before)
  end

  # G5 Axionyx du 17/11 02h15 : la zone de silence de la norme (4 modules) est réellement blanche sur l'étiquette
  # imprimée, mesurée dans le PDF : marge de l'image (2 modules) + papier jusqu'au premier texte au-dessus, jusqu'à la
  # légende au-dessous, jusqu'au bord de chaque côté.
  def quiet_zone_in_modules(pdf, token)
    page = PDF::Reader.new(StringIO.new(pdf)).pages.first
    w, _b, _c, _h, x, y = page.raw_content.scan(%r{([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) cm\s*/I\d+ Do}).last.map(&:to_f)
    # Géométrie exacte de l'image (rqrcode : module de floor(400 / (n + 2 × marge)) pixels, reste réparti en bordure).
    count = QrImage.module_count(token)
    module_px = (400.0 / (count + (2 * LabelPdf::LABEL_QUIET_ZONE))).floor
    border_px = ((400 - (module_px * count)) / 2.0).floor
    scale = w / 400
    cell = module_px * scale
    dark = { left: x + (border_px * scale), bottom: y + (border_px * scale) }
    dark[:right] = dark[:left] + (count * cell)
    dark[:top] = dark[:bottom] + (count * cell)
    above = page.runs.select { |run| run.y > dark[:top] }.map { |run| run.y - (0.25 * run.font_size) }.min
    below = page.runs.select { |run| run.y < dark[:bottom] }.map { |run| run.y + (0.8 * run.font_size) }.max
    paper = page.attributes[:MediaBox][2]
    { left: dark[:left], right: paper - dark[:right], top: above - dark[:top], bottom: dark[:bottom] - below }.transform_values { |pt| (pt / cell).round(2) }
  end

  it "laisse 4 modules de blanc réel autour du QR sur les quatre côtés, à la taille de module d'avant" do
    label = with_tenant(acme) { described_class.new(check_in) }
    token = label.instance_variable_get(:@content).qr
    pdf = with_tenant(acme) { label.render }
    expect(quiet_zone_in_modules(pdf, token).values).to all(be >= 4)
    inner = (62 - 6) * LabelPdf::MM # étiquette de 62 mm, marges de 3 mm : le carré du QR garde toute la largeur utile
    expect(PDF::Reader.new(StringIO.new(pdf)).pages.first.raw_content).to match(/#{format("%.3f", inner).sub(/0+\z/, "")}\d* 0(\.0)? 0(\.0)? /)
  end

  it "laisse aussi 4 modules de blanc réel autour du QR court de l'aperçu de l'éditeur" do
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    pdf = with_tenant(acme) { described_class.preview(type, site.site_tenant_for(acme), host_name: "David Favre").render }
    expect(quiet_zone_in_modules(pdf, "apercu").values).to all(be >= 4)
  end
end
