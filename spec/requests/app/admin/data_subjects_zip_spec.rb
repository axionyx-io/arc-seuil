# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-04 (export de toutes les données d'une personne) × VIS-13 (PLAN l.109 « RGPD-04 inclut les
# documents ») : archive ZIP avec le JSON, le PDF et les documents déposés par CETTE personne dans l'entité courante,
# déchiffrés, nommés sans le nom d'origine ; produite en mémoire (aucun fichier écrit sur disque) ; rien d'une autre
# entité, même pour une homonyme ; export journalisé avec son format et le nombre de documents.
RSpec.describe "Export complet d'une personne avec ses documents (RGPD-04, VIS-13)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ]) }
  let(:acme_pdf) { "%PDF-1.4\n% attestation Acme\n".b + ("a".b * 300) }
  let(:globex_pdf) { "%PDF-1.4\n% attestation Globex\n".b + ("g".b * 300) }

  before { map_groups!(acme) }

  # Visiteuse (homonyme dans chaque entité) avec un questionnaire et un document déposé.
  def deposit(tenant, bytes, filename)
    with_tenant(tenant) do
      visitor = create(:visitor, first_name: "Lise", last_name: "Meitner", email: "lise@#{tenant.slug}.example")
      visit = create(:visit, site: hall, scheduled_at: 2.days.from_now)
      participation = create(:visit_visitor, visit: visit, visitor: visitor, questionnaire_at: Time.current)
      document = participation.documents.create!(request_key: "assurance", uploaded_at: Time.current)
      document.file.attach(io: StringIO.new(bytes), filename: filename, content_type: "application/pdf")
      visitor
    end
  end

  def entries(zip_bytes)
    files = {}
    Zip::File.open_buffer(StringIO.new(zip_bytes)) { |zip| zip.each { |entry| files[entry.name] = entry.get_input_stream.read } }
    files
  end

  def export_zip(visitor)
    sign_in("b.keller")
    get "/app/admin/data_subjects/#{visitor.public_id}/export.zip"
  end

  # Fichiers du projet (tmp/) et du répertoire temporaire du système, là où un ZIP sur disque serait écrit.
  def files_on_disk
    (Dir.glob(Rails.root.join("tmp/**/*")) + Dir.glob(File.join(Dir.tmpdir, "**/*")))
      .reject { |path| path.include?("/tmp/capybara/") || path.include?("/tmp/cache/") }
  end

  it "rend le document déchiffré de cette personne, sans son nom d'origine, avec le JSON et le PDF, rien de Globex" do
    lise = deposit(acme, acme_pdf, "Assurance Lise Meitner domicile.pdf")
    deposit(globex, globex_pdf, "assurance-globex.pdf")
    export_zip(lise)
    expect([ response.status, response.media_type, response.headers["Cache-Control"] ]).to eq([ 200, "application/zip", "no-store" ])
    files = entries(response.body)
    document = files.keys.grep(%r{\Adocuments/}).sole
    expect(document).to match(%r{\Adocuments/\d{4}-\d{2}-\d{2}-assurance-\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\.pdf\z}) # jamais le nom d'origine ni l'identifiant séquentiel (public_id)
    expect(files.fetch(document)).to eq(acme_pdf)
    expect(files.keys).to include("donnees.json", "donnees.pdf")
    expect(JSON.parse(files.fetch("donnees.json")).dig("questionnaires", 0, "documents", 0, "file")).to eq(document)
    expect(files.values.join).not_to include("Globex", "lise@globex.example")
  end

  it "produit l'archive en mémoire (aucun fichier écrit sur disque) et journalise format et nombre de documents" do
    lise = deposit(acme, acme_pdf, "a.pdf")
    before = files_on_disk
    export_zip(lise)
    expect(response).to have_http_status(:ok)
    expect(files_on_disk - before).to eq([])
    event = with_tenant(acme) { AuditEvent.where(action: "subject.exported").sole }
    expect(event.after_data).to include("format" => "zip", "documents" => 1, "visitor" => lise.public_id)
  end

  it "ne rend rien d'une autre entité : la personne de Globex est introuvable pour Acme" do
    deposit(acme, acme_pdf, "a.pdf")
    other = deposit(globex, globex_pdf, "g.pdf")
    export_zip(other)
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include("Globex")
    expect(with_tenant(acme) { AuditEvent.where(action: "subject.exported").count }).to eq(0)
  end

  it "reste réservé à privacy.manage" do
    lise = deposit(acme, acme_pdf, "a.pdf")
    sign_in("a.martin")
    get "/app/admin/data_subjects/#{lise.public_id}/export.zip"
    expect(response.status).to be_in([ 403, 404 ])
    expect(response.body).not_to include("%PDF")
  end
end
