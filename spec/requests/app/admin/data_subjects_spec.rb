# frozen_string_literal: true

require "rails_helper"

# RGPD-04 : retrouver un visiteur, exporter toutes ses données de l'entité, les effacer en une opération ; jamais une
# autre entité ; signatures en ajout seul anonymisées par leur visiteur ; tout est journalisé sans nom.
RSpec.describe "Demandes des personnes (RGPD-04)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme, globex ]) }
  let(:marie) { with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example") } }
  let(:pierre) { with_tenant(acme) { create(:visitor, first_name: "Pierre", last_name: "Curie", email: "pierre@radium.example") } }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      alone = create(:visit, site: hall, purpose: "Audit", scheduled_at: 3.days.ago, status: "left")
      create(:visit_visitor, visit: alone, visitor: marie)
      create(:check_in, visit: alone, visitor: marie, site: hall, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour, # visite finie
                        answers: { "vehicle" => "VD 1" })
      shared = create(:visit, site: hall, scheduled_at: 2.days.ago, status: "left")
      create(:visit_visitor, visit: shared, visitor: marie)
      create(:visit_visitor, visit: shared, visitor: pierre)
      signed = create(:check_in, visit: shared, visitor: marie, site: hall, arrived_at: 2.days.ago, left_at: 2.days.ago + 1.hour)
      create(:signature, visitor: marie, check_in: signed, policy: create(:policy))
    end
    with_tenant(globex) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@globex.example") }
  end

  it "retrouve la personne dans l'entité seulement et exporte toutes ses données" do
    sign_in("b.keller")
    get "/app/admin/data_subjects", params: { q: "curie" }, as: :json
    expect(response.parsed_body["subjects"].pluck("public_id")).to contain_exactly(marie.public_id, pierre.public_id)
    get "/app/admin/data_subjects/#{marie.public_id}/export"
    data = response.parsed_body
    expect(data["identity"]).to include("email" => "marie@radium.example")
    expect(data["visits"].size).to eq(2)
    expect(data["check_ins"].pluck("answers")).to include({ "vehicle" => "VD 1" })
    expect(data["signatures"].size).to eq(1)
    expect(response.body).not_to include("globex")
  end

  # Plan du lot 3 (RGPD-04 : « export JSON + PDF ») : le PDF rend le MÊME document que le JSON, sans rien de plus.
  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n")
  def squeeze(text) = text.to_s.gsub(/\s+/, "")
  def leaves(node) = node.is_a?(Hash) ? node.values.flat_map { |v| leaves(v) } : (node.is_a?(Array) ? node.flat_map { |v| leaves(v) } : [ node ])

  # Horloge figée (13/11, rouge de bin/ci-fresh) : les deux exports, JSON puis PDF, portent chacun leur heure de génération ;
  # un changement de seconde entre les deux requêtes laissait une heure inconnue dans le PDF.
  it "exporte aussi en PDF : chaque valeur du JSON y figure, et rien d'autre qu'elles et les libellés", :frozen_clock do
    with_tenant(acme) { marie.update!(first_name: "Мария", phone: "+30 Ρ-Ω") } # cyrillique, grec
    sign_in("b.keller")
    get "/app/admin/data_subjects/#{marie.public_id}/export"
    data = response.parsed_body
    get "/app/admin/data_subjects/#{marie.public_id}/export.pdf"
    expect(response.media_type).to eq("application/pdf")
    expect(response.headers["Cache-Control"]).to include("no-store")
    text = squeeze(pdf_text(response.body))

    values = leaves(data.except("generated_at")).compact.map(&:to_s).reject(&:empty?)
    expect(values).to include("Мария", "+30 Ρ-Ω", "VD 1", "marie@radium.example", "Audit")
    # Valeur codée (statut, canal, règlement, oui/non) : traduite dans le PDF (audit neutre du 26/11), brute dans le JSON.
    coded = I18n.t("subject_export_pdf.values").values.reduce({}) { |all, group| all.merge(group.transform_keys(&:to_s)) }
    expect(values.reject { |value| text.include?(squeeze(value)) || text.include?(squeeze(coded[value])) }).to eq([])
    expect(text).not_to include("?") # tous les caractères sont dans la police

    # Retirer les valeurs, les clés du JSON et les libellés : il ne reste que ponctuation et compteurs.
    labels = leaves(I18n.t("subject_export_pdf")) + [ "·" ] + data.flat_map { |_, v| v.is_a?(Array) ? v.flat_map { |row| row.keys } : (v.is_a?(Hash) ? v.keys : []) } +
             data["check_ins"].flat_map { |c| c["answers"].to_h.keys } + # « Réponses · <champ> » : clé du champ de l'entité
             # Champ structuré d'une ligne (accord SMS de la visite, NOT-07) : libellé « clé.sous-clé » du PDF.
             data.values.grep(Array).flatten.grep(Hash).flat_map { |row| row.select { |_, v| v.is_a?(Hash) }.flat_map { |k, v| v.keys.map { |sub| "#{k}.#{sub}" } } }
    rest = (values + [ data["generated_at"] ] + labels.map(&:to_s)).map { |s| squeeze(s) }.sort_by { |s| -s.length }
                                                                    .reduce(text) { |acc, s| acc.gsub(s, "") }
    expect(rest).to match(/\A[:()\d]*\z/), rest

    events = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "subject.exported" }
    expect(events.map { |e| JSON.parse(e.after)["format"] }).to eq(%w[json pdf])
    expect(response.body).not_to include("globex")
  end

  # Lot du 11/12, item 1 : les idéogrammes s'impriment (PdfFonts) ; seul un caractère qu'AUCUNE police ne contient
  # (hiéroglyphe U+13000) retombe sur « ? », signalé en tête.
  it "imprime les idéogrammes, signale en tête du PDF un caractère absent des polices et renvoie au JSON, qui garde la valeur exacte" do
    with_tenant(acme) { marie.update!(company: "東京研究所 \u{13000}") }
    sign_in("b.keller")
    get "/app/admin/data_subjects/#{marie.public_id}/export.pdf"
    text = pdf_text(response.body)
    expect(text).to include("remplacés par « ? »")
    expect(squeeze(text)).to include("Entreprise:東京研究所?")
    get "/app/admin/data_subjects/#{marie.public_id}/export"
    expect(response.parsed_body.dig("identity", "company")).to eq("東京研究所 \u{13000}")
  end

  it "efface en une opération : visite seule supprimée, visite partagée gardée pour l'autre, signé anonymisé" do
    sign_in("b.keller")
    delete "/app/admin/data_subjects/#{marie.public_id}", as: :json
    expect(response).to have_http_status(:unprocessable_content) # confirmation explicite
    delete "/app/admin/data_subjects/#{marie.public_id}", params: { confirm: "erase" }, as: :json
    expect(response.parsed_body).to include("erased" => true)
    state = with_tenant(acme) do
      remaining = Visitor.find(marie.id)
      { identity: [ remaining.first_name, remaining.last_name, remaining.email ], found: Visitor.search("curie").pluck(:id),
        pierre_kept: VisitVisitor.where(visitor: pierre).exists?, answers: CheckIn.where(visitor: marie).pluck(:data).compact }
    end
    # Marie, liée à une signature (ajout seul), est anonymisée ; Pierre garde la visite partagée.
    expect(state).to eq(identity: [ nil, "—", nil ], found: [ pierre.id ], pierre_kept: true, answers: [])
    expect(with_tenant(globex) { Visitor.count }).to eq(1)
    texts = CrossTenant::AuditTrail.events_for(acme).map { |e| [ e.before, e.after ].compact.join }.join
    expect(texts).not_to include("Curie", "Marie", "radium")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("subject.erased")
  end

  it "est réservé à privacy.manage (administrateur)" do
    sign_in("a.martin")
    get "/app/admin/data_subjects", params: { q: "curie" }, as: :json
    expect(response).to have_http_status(:forbidden)
  end

  # Audit de recette du 16/11 (URG-01) : un effacement ne fait jamais disparaître une personne de la liste d'urgence.
  it "refuse l'effacement d'une personne présente sur un site en évacuation, avec un message, et l'accepte après" do
    check_in = with_tenant(acme) { create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: marie) }
    admin = sign_in("b.keller")
    evacuation, = CrossTenant::Emergency.start!(hall, AuthContext.new(admin, acme), drill: true)
    delete "/app/admin/data_subjects/#{marie.public_id}", params: { confirm: "erase" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["details"]).to eq([ I18n.t("app.admin.subject_during_evacuation") ])
    expect(with_tenant(acme) { CheckIn.exists?(check_in.id) }).to be(true)
    CrossTenant::Emergency.end!(evacuation, AuthContext.new(admin, acme))
    delete "/app/admin/data_subjects/#{marie.public_id}", params: { confirm: "erase" }, as: :json
    expect(response).to have_http_status(:ok)
  end
end
