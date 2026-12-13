# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-06 (rapport post-évacuation : durée, nombre de présents, en sécurité, non pointés) : compteurs
# du site gardés sans nom ; PDF nominatif des seuls non pointés de l'entité qui le demande ; réservé à evacuation.manage ;
# journalisé.
RSpec.describe "Rapport post-évacuation (URG-06)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ], assembly_points: [ { "key" => "parking", "name_i18n" => { "fr" => "Parking" } } ]) }

  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n")

  def person(tenant, name)
    with_tenant(tenant) { create(:check_in, visit: create(:visit, site: hall), site: hall, arrived_at: 1.hour.ago, visitor: create(:visitor, last_name: name)) }
  end

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  # Exercice terminé : Sauvé en sécurité au parking, Parti sorti, Introuvable et GlobexIntrouvable non pointés, 12 min.
  def finished_drill
    safe = person(acme, "Sauvé")
    gone = person(acme, "Parti")
    person(acme, "Introuvable")
    person(globex, "GlobexIntrouvable")
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: safe.public_id, point: "parking" }, as: :json
    with_tenant(acme) { gone.update!(left_at: Time.current, departure_origin: "desk") }
    travel 12.minutes
    patch "/app/evacuations/#{id}/end", as: :json
    id
  end

  it "compte présents, en sécurité, sortis et non pointés avec la durée, sans aucun nom en base" do
    travel_to(Time.current.change(usec: 0)) do
      id = finished_drill
      get "/app/evacuations/#{id}/report", as: :json
      expect(response.parsed_body["report"]).to include("drill" => true, "duration_s" => 720, "people" => 4, "safe" => 1, "left" => 1,
                                                        "missing" => 2, "missing_here" => 1, "points" => { "parking" => 1 })
    end
    expect(with_tenant(acme) { Evacuation.sole.report.to_json }).not_to include("Introuvable", "Sauvé")
    expect(CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "export.created" }.map { |e| JSON.parse(e.after)["type"] })
      .to include("evacuation_report")
  end

  it "nomme dans le PDF les seuls non pointés de l'entité qui le lit, les autres entités du site comptées seulement" do
    travel_to(Time.current.change(usec: 0)) do
      id = finished_drill
      get "/app/evacuations/#{id}/report.pdf"
      expect([ response.status, response.media_type, response.headers["Cache-Control"] ]).to eq([ 200, "application/pdf", "no-store" ])
      text = pdf_text(response.body)
      expect(text).to include("Rapport d'évacuation", "Introuvable", "EXERCICE", "12 min")
      expect(text).not_to include("GlobexIntrouvable", "Sauvé")
      delete "/app/session"
      sign_in("h.rochat", slug: "globex") # l'autre entité du site a son propre rapport, avec ses seuls noms
      get "/app/evacuations/#{id}/report.pdf"
      globex_text = pdf_text(response.body)
      expect(globex_text).to include("GlobexIntrouvable")
      expect(globex_text.scan(/\bIntrouvable\b/).size + [ "Sauvé", "Parti" ].count { |n| globex_text.include?(n) }).to eq(0)
    end
  end

  # Contrôle de gel n4 de la revue de code (16/11) : en français, 0 tombait dans « one » et le rapport sans non pointé annonçait
  # « 1 personne ».
  it "annonce 0 personne, jamais 1, dans le rapport en français d'une évacuation sans non pointé" do
    travel_to(Time.current.change(usec: 0)) do
      safe = person(acme, "Sauvé")
      sign_in("c.rossi")
      post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
      id = response.parsed_body.dig("evacuation", "public_id")
      post "/app/evacuations/#{id}/roll_call/marks", params: { check_in: safe.public_id, point: "parking" }, as: :json
      travel 5.minutes
      patch "/app/evacuations/#{id}/end", as: :json
      get "/app/evacuations/#{id}/report.pdf"
      text = pdf_text(response.body)
      expect(text).to include("Rapport d'évacuation", "0 personne")
      expect(text).not_to include("1 personne", "Sauvé")
    end
  end

  # Décision d'Axionyx du 16/11 19h02 : un non pointé au nom arabe ou hébreu s'imprime lié et de droite à gauche.
  it "imprime un non pointé au nom arabe ou hébreu lié et de droite à gauche dans le rapport" do
    travel_to(Time.current.change(usec: 0)) do
      person(acme, "فاطمة الزهراء")
      person(acme, "שרה לוי")
      sign_in("c.rossi")
      post "/app/evacuations", params: { site: hall.public_id, drill: true }, as: :json
      id = response.parsed_body.dig("evacuation", "public_id")
      travel 5.minutes
      patch "/app/evacuations/#{id}/end", as: :json
      get "/app/evacuations/#{id}/report.pdf"
      text = pdf_text(response.body)
      expect(text).to include("\u0621\uFE8D\uFEAE\uFEEB\uFEB0\uFEDF\uFE8D \uFE94\uFEE4\uFEC3\uFE8E\uFED3", "יול הרש")
      expect(text).not_to include("فاطمة", "שרה לוי")
    end
  end

  it "garde dans le PDF le non pointé qui a badgé sa sortie après la fin, comme le compteur figé (G5 18h42)" do
    travel_to(Time.current.change(usec: 0)) do
      id = finished_drill
      travel 5.minutes
      with_tenant(acme) { CheckIn.where(left_at: nil).find_each { |c| c.update!(left_at: Time.current, departure_origin: "desk") } }
      get "/app/evacuations/#{id}/report.pdf"
      expect(pdf_text(response.body)).to include("Introuvable", "dont 1 d'autres entités") # others = figés − nommés, inchangé
      get "/app/evacuations/#{id}/report", as: :json
      expect(response.parsed_body["report"]).to include("missing" => 2, "missing_here" => 1)
    end
  end

  it "nomme les points de rassemblement par leur nom traduit dans le PDF, jamais par leur clé (G5 18h50)" do
    travel_to(Time.current.change(usec: 0)) do
      id = finished_drill
      get "/app/evacuations/#{id}/report.pdf"
      expect(pdf_text(response.body)).to include("Parking : 1")
      expect(pdf_text(response.body)).not_to include("parking : 1")
    end
  end

  it "reprend la durée des horodatages pour une évacuation terminée avant URG-06, et affiche « — » au lieu d'un compteur absent" do
    travel_to(Time.current.change(usec: 0)) do
      id = finished_drill
      with_tenant(acme) { Evacuation.sole.update_columns(report: { "people" => 4, "safe" => 1, "left" => 1 }) } # rubocop:disable Rails/SkipsModelValidations
      get "/app/evacuations/#{id}/report", as: :json
      expect(response.parsed_body["report"]).to include("duration_s" => 720, "missing" => nil)
      get "/app/evacuations/#{id}/report.pdf"
      expect(pdf_text(response.body)).to include("Durée : 12 min", "non pointés : —")
    end
  end

  it "réserve le rapport à qui gère l'évacuation, et à une évacuation terminée" do
    sign_in("c.rossi")
    post "/app/evacuations", params: { site: hall.public_id }, as: :json
    id = response.parsed_body.dig("evacuation", "public_id")
    get "/app/evacuations/#{id}/report", as: :json
    expect(response).to have_http_status(:not_found) # en cours : la liste d'urgence, pas le rapport
    patch "/app/evacuations/#{id}/end", as: :json
    delete "/app/session"
    sign_in("d.favre")
    get "/app/evacuations/#{id}/report", as: :json
    expect(response.status).to be_in([ 403, 404 ])
  end

  # Revue sécurité 691d090 (LOW) : rapport lisible 7 jours après la fin, lecture du site journalisée cross_tenant.read.
  it "journalise la lecture des compteurs du site partagé (cross_tenant.read), et ne sert plus le rapport après 7 jours" do
    id = finished_drill
    get "/app/evacuations/#{id}/report", as: :json
    expect(response).to have_http_status(:ok)
    read = with_tenant(acme) { AuditEvent.where(action: "cross_tenant.read").last.after_data }
    expect(read).to eq("tenants" => [ acme.id, globex.id ].sort, "scope" => "evacuation_report")
    travel 7.days + 1.minute
    sign_in("c.rossi") # nouvelle session : l'ancienne a expiré
    get "/app/evacuations/#{id}/report", as: :json
    expect(response).to have_http_status(:not_found)
  end
end
