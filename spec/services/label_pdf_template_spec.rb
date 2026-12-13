# frozen_string_literal: true

require "rails_helper"
require "pdf/reader"

# Exigences couvertes : REC-10 (modèles d'étiquette personnalisables : champs, logo, photo ; impression conditionnelle
# selon le type) : champs choisis et leur ordre, champs non choisis absents, logo du site, photo seulement si consentie,
# QR de sortie toujours imprimé, mise en page standard sans modèle.
RSpec.describe LabelPdf, :roles do # modèle d'étiquette par type de visiteur (REC-10)
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "contractor" } } }
  let(:check_in) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", company: "Atome SA")
      create(:check_in, visit: create(:visit, site: site, visitor_type: type, host_user: create(:user, name: "David Favre")), visitor: visitor, site: site)
    end
  end
  let(:png) { QrImage.png("image-de-test", size: 120) }

  def render = with_tenant(acme) { LabelPdf.new(check_in.reload).render }

  def reader(pdf) = PDF::Reader.new(StringIO.new(pdf))

  def text(pdf) = reader(pdf).pages.map(&:text).join(" ").squish

  def images(pdf) = reader(pdf).pages.first.xobjects.values.count { |x| x.hash[:Subtype] == :Image }

  it "imprime les champs choisis dans l'ordre choisi, et aucun autre" do
    with_tenant(acme) { type.update!(label_fields: %w[visitor_type name host]) }
    content = text(render)
    expect(content.index("Intervenant")).to be < content.index("Lise Meitner")
    expect(content.index("Lise Meitner")).to be < content.index("David Favre")
    expect(content).not_to include("Atome SA", "Acme SA")
  end

  it "garde la mise en page standard sans modèle, et refuse un modèle invalide" do
    expect(text(render)).to include("Acme SA", "Lise Meitner", "Atome SA", "David Favre")
    with_tenant(acme) do
      expect(type.update(label_fields: %w[name name])).to be(false)
      expect(type.update(label_fields: %w[name email])).to be(false)
      expect(type.update(label_fields: [])).to be(false)
    end
  end

  it "imprime la photo seulement si le visiteur l'a acceptée, et le QR de sortie toujours" do
    with_tenant(acme) { type.update!(label_fields: VisitorType::LABEL_FIELDS) }
    expect(images(render)).to eq(1) # QR seul : ni photo consentie, ni logo
    with_tenant(acme) { check_in.photo.attach(io: StringIO.new(png), filename: "photo.png", content_type: "image/png") }
    expect(images(render)).to eq(1) # image présente sans consentement enregistré : jamais imprimée
    with_tenant(acme) { check_in.update!(photo_consent_at: Time.current) }
    expect(images(render)).to eq(2) # photo consentie + QR
  end

  it "imprime le logo PNG du thème du site, jamais un logo SVG" do
    with_tenant(acme) { type.update!(label_fields: %w[logo name]) }
    site_tenant = site.site_tenant_for(acme)
    site_tenant.logo.attach(io: StringIO.new(png), filename: "logo.png", content_type: "image/png")
    expect(images(render)).to eq(2) # logo + QR
    site_tenant.logo.attach(io: StringIO.new(%(<svg xmlns="http://www.w3.org/2000/svg"/>)), filename: "logo.svg", content_type: "image/svg+xml")
    expect(images(render)).to eq(1)
  end

  it "garde le QR de sortie même quand tous les champs sont choisis sur le support standard" do
    with_tenant(acme) do
      type.update!(label_fields: VisitorType::LABEL_FIELDS)
      check_in.photo.attach(io: StringIO.new(png), filename: "photo.png", content_type: "image/png")
      check_in.update!(photo_consent_at: Time.current)
    end
    site.site_tenant_for(acme).logo.attach(io: StringIO.new(png), filename: "logo.png", content_type: "image/png")
    tokens = []
    allow(QrImage).to receive(:png).and_wrap_original { |original, token, **opts| tokens << token && original.call(token, **opts) }
    pdf = render
    expect(reader(pdf).page_count).to eq(1)
    expect(QrToken.verify!(tokens.last, :departure).public_id).to eq(check_in.public_id)
  end

  it "imprime à l'arrivée selon le type : rien pour un type sans étiquette, le modèle du type sinon" do
    printer = Seuil::Adapters::Printing::Fake.new # imprimante de serveur : l'impression part en job à l'arrivée
    allow(Seuil::Adapters).to receive(:name_for).and_call_original
    allow(Seuil::Adapters).to receive(:name_for).with(:printing, tenant: acme).and_return("fake")
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:printing, tenant: acme).and_return(printer)
    printed = []
    allow(printer).to receive(:print_label).and_wrap_original { |original, io, **opts| printed << io.read.tap { io.rewind } && original.call(io, **opts) }
    queued = -> { SolidQueue::Job.where(class_name: "LabelPrintJob", finished_at: nil).count }

    with_tenant(acme) { type.update!(print_label: false, label_fields: %w[visitor_type name]) }
    expect { with_tenant(acme) { ArrivalRecorder.print_label!(check_in.reload) } }.not_to(change { queued.call })

    with_tenant(acme) { type.update!(print_label: true) }
    expect { with_tenant(acme) { ArrivalRecorder.print_label!(check_in.reload) } }.to change { queued.call }.by(1)
    with_tenant(acme) { LabelPrintJob.perform_now(check_in, "auto") }
    content = text(printed.last)
    expect(content.index("Intervenant")).to be < content.index("Lise Meitner")
    expect(content).not_to include("Atome SA", "David Favre")
  ensure
    SolidQueue::Job.where(class_name: "LabelPrintJob").delete_all
  end

  # Revue review_rec10_audit (MEDIUM) : même moteur que la liste d'urgence ; le nom s'imprime dans toute écriture.
  it "imprime le nom du visiteur en chinois et en cyrillique tel quel, sans « ? »" do
    with_tenant(acme) { check_in.visitor.update!(first_name: "小明", last_name: "王", company: "Компания") }
    expect(text(render)).to include("小明 王", "Компания")
    expect(text(render)).not_to include("?")
  end
end
