# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-05, VIS-01, VIS-10, V2-4 (Axionyx 02/12, vocal 42 : « bonjour Madame Exempla ou Monsieur Specimen »)
# — prérequis relevé par Axionyx : le produit n'avait aucun champ civilité. Liste fermée ms / mr / vide, champ
# standard facultatif de chaque type (formulaire du kiosque), saisie au back-office (nouvelle visite), carnet d'adresses
# et import ; jamais devinée. Une valeur hors liste est refusée.
RSpec.describe "Civilité du visiteur (V2-4)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.find { |t| t.key == "visitor" } } }

  def csv(body) = Rack::Test::UploadedFile.new(StringIO.new(body), "text/csv", original_filename: "export.csv")

  before { map_groups!(acme) }

  it "est un champ standard facultatif de chaque type, liste fermée Madame/Monsieur en FR, DE et EN" do
    field = with_tenant(acme) { visitor_type.form_fields.find_by!(key: "salutation") }
    expect([ field.kind, field.requirement, field.option_values ]).to eq([ "list", "optional", %w[ms mr] ])
    expect(%w[fr de en].map { |l| field.option_label("ms", l) }).to eq(%w[Madame Frau Ms])
    expect(%w[fr de en].map { |l| field.option_label("mr", l) }).to eq(%w[Monsieur Herr Mr])
    expect(FormField::STANDARD_KEYS.first).to eq("salutation")
    expect(with_tenant(acme) { build(:visitor, last_name: "X", salutation: "dr").valid? }).to be(false)
  end

  # La réponse d'un sans-rendez-vous ne renvoie jamais ce qu'il a tapé (KIO-09) : la tablette compose « Bonjour Madame Curie »
  # avec sa propre saisie (spec système point 4) ; le serveur garde la civilité sur la fiche.
  it "au kiosque, le nouveau visiteur la choisit ; la réponse ne la renvoie pas ; une valeur inventée est refusée" do
    kiosk = create(:kiosk, site: site)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    answers = { salutation: "x", first_name: "Marie", last_name: "Curie" }
    params = { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme), locale: "fr" }
    post "/kiosk/check_ins", params: params.merge(answers: answers)
    expect(response.parsed_body["fields"]).to have_key("salutation")
    post "/kiosk/check_ins", params: params.merge(answers: answers.merge(salutation: "ms"))
    expect(response).to have_http_status(:created)
    expect(response.parsed_body).not_to have_key("greeting")
    expect(response.body).not_to include("Curie")
    expect(with_tenant(acme) { CheckIn.sole.visitor.salutation }).to eq("ms")
  end

  it "se saisit à la nouvelle visite, se lit au carnet, et s'importe (Madame, Monsieur, vide)" do
    sign_in("a.martin")
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: 1.day.from_now.strftime("%Y-%m-%d 10:00") },
                                  visitors: [ { salutation: "mr", first_name: "Jean", last_name: "Specimen", email: "jean.specimen@exemple.ch" } ] }
    expect(response).to have_http_status(:created)
    get "/app/visitors", params: { q: "Specimen" }
    expect(response.parsed_body["visitors"].sole).to include("salutation" => "mr", "last_name" => "Specimen")
    get "/app/visitors/import_template"
    expect(response.body).to start_with("Civilité;Prénom;Nom")
    post "/app/visitors/import", params: { book: "shared", apply: "1", file: csv(<<~CSV) }
      Civilité;Prénom;Nom;E-mail
      Madame;Camille;Exempla;camille.exempla@exemple.ch
      Herr;Hans;Muster;
      ;Alex;Neutre;
      Docteur;Zoé;Refus;
    CSV
    expect(response.parsed_body.slice("created", "rejected")).to eq("created" => 3, "rejected" => 1)
    salutations = with_tenant(acme) { Visitor.where(last_name_normalized: %w[exempla muster neutre]).to_h { |v| [ v.last_name, v.salutation ] } }
    expect(salutations).to eq("Exempla" => "ms", "Muster" => "mr", "Neutre" => nil)
  end
end
