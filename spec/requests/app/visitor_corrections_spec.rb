# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, KIO-04, SEC-02, RGPD-02, RGPD-04, V2-2
# Point 2 de la fiche V2 (plan rév. 4, §5) : proposition « Corrections du visiteur ».
# - Créée à l'arrivée si la fiche montrée a été corrigée (une par passage, journal sans valeurs) ; jamais appliquée seule.
# - Appliquer : valeurs non vides sur la fiche, passage + participation + tâches rattachés ensemble,
#   fiche de la borne retirée sans autre historique, gardée et marquée sinon ; ligne effacée ; liste de surveillance sur
#   l'ancien ET le nouveau nom ; refus clair si deux passages ouverts en résulteraient.
# - Ignorer : fiche intacte, ligne effacée. Droits : VisitorPolicy#update? (+ phone? pour le téléphone).
RSpec.describe "Accueil : corrections du visiteur (point 2)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  # Téléphone et fonction montrés (facultatifs) dans chaque type : la fiche les montre, une correction peut les proposer.
  let(:visitor_type) do
    with_tenant(acme) do
      types = VisitorType.install_defaults!
      FormField.where(key: %w[phone job_title]).update_all(requirement: "optional") # rubocop:disable Rails/SkipsModelValidations
      types.find { |t| t.key == "visitor" }
    end
  end
  let(:camille) do
    with_tenant(acme) do
      create(:visitor, first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil", email: "camille.exempla@exemple.ch",
                       salutation: "ms", phone: "+41795550153")
    end
  end

  before do
    map_groups!(acme)
    visitor_type # types installés avant la fiche montrée (champs visibles)
    with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.ago, status: "left")
      create(:visit_visitor, visit: visit, visitor: camille, status: "left")
      create(:check_in, visit: visit, visitor: camille, site: hall, arrived_at: 1.day.ago, left_at: 1.day.ago + 1.hour)
    end
  end

  def arrive(answers, status: :created, **extra)
    post "/kiosk/activate", params: { code: create(:kiosk, site: hall).issue_activation_code! }
    post "/kiosk/returning", params: { tenant: acme.public_id, email: camille.email, locale: "fr" }
    post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: response.parsed_body.dig("candidates", 0, "ref"), locale: "fr" }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       returning: response.parsed_body["token"], answers: answers, locale: "fr" }.merge(extra)
    expect(response).to have_http_status(status)
    response.parsed_body.tap { reset! }
  end

  # Renvoi de la tablette après un refus « autre personne » (revue N6) : SANS jeton, nouvelle personne ordinaire.
  def walk_in(answers)
    post "/kiosk/activate", params: { code: create(:kiosk, site: hall).issue_activation_code! }
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: answers, locale: "fr" }
    expect(response).to have_http_status(:created)
    reset!
  end

  def card = { salutation: "ms", first_name: "Camille", last_name: "Exempla", company: "Exempla Conseil" }
  def correction = with_tenant(acme) { VisitorCorrection.sole }
  def audit(action) = with_tenant(acme) { AuditEvent.where(action: action).order(:id).last }

  def reception! = sign_in("a.martin")

  describe "à l'arrivée" do
    it "rien de changé (ni champ vidé, ni nom en majuscules) : aucune proposition, aucun journal" do
      arrive(card.merge(first_name: "CAMILLE", company: ""))
      expect(with_tenant(acme) { VisitorCorrection.count }).to eq(0)
      expect(audit("kiosk.visitor_correction_proposed")).to be_nil
    end

    it "entreprise et téléphone corrigés : une proposition sur la fiche montrée, journal sans valeurs, fiche intacte" do
      arrive(card.merge(company: "Globex SA", phone: "079 555 01 99"))
      expect(with_tenant(acme) { correction.visitor }).to eq(camille)
      expect(correction.proposed_changes).to eq("company" => [ "Exempla Conseil", "Globex SA" ], "phone" => [ "+41795550153", "079 555 01 99" ])
      expect(audit("kiosk.visitor_correction_proposed").after_data).to eq("correction" => correction.public_id, "fields" => %w[company phone])
      expect(audit("kiosk.visitor_correction_proposed").after.to_s).not_to include("Globex", "555")
      expect(with_tenant(acme) { camille.reload.company }).to eq("Exempla Conseil")
      raw = ActiveRecord::Base.connection.select_value("SELECT proposed_changes FROM visitor_corrections")
      expect(raw).not_to include("Globex")
    end

    # Revue H1 : un champ montré sur la fiche mais MASQUÉ par le type choisi reste déclaré (imprimé, contrôlé,
    # proposé) ; une valeur invalide n'est jamais proposée.
    it "type qui masque l'entreprise : déclarée sur le passage, vue par la liste de surveillance, proposée" do
      with_tenant(acme) do
        visitor_type.form_fields.where(key: "company").update_all(requirement: "hidden") # rubocop:disable Rails/SkipsModelValidations
        create(:watchlist_entry, first_name: "Camille", last_name: "Exempia", company: "Globex SA")
      end
      arrive(card.merge(company: "Globex SA"))
      with_tenant(acme) do
        check_in = CheckIn.order(:id).last
        expect(check_in.declared_company).to eq("Globex SA")
        expect(WatchlistAlert.where(check_in: check_in).map { |a| [ a.matched_on, a.match_kind ] }).to eq([ %w[declared approximate] ])
        expect(correction.proposed_changes).to eq("company" => [ "Exempla Conseil", "Globex SA" ])
      end
    end

    it "e-mail ou téléphone invalides, montrés mais masqués dans le type choisi : jamais proposés" do
      with_tenant(acme) { visitor_type.form_fields.where(key: %w[email phone]).update_all(requirement: "hidden") } # rubocop:disable Rails/SkipsModelValidations
      arrive(card.merge(company: "Globex SA", email: "pas-une-adresse", phone: "abc"))
      expect(correction.proposed_changes.keys).to eq([ "company" ])
    end

    it "nom corrigé : visite sous l'identité tapée (jeton retiré), proposition sur la fiche montrée" do
      arrive(card.merge(last_name: "Exempla-Martin"))
      with_tenant(acme) do
        expect(CheckIn.order(:id).last.visitor).not_to eq(camille)
        expect(correction.visitor).to eq(camille)
        expect(correction.kiosk_contact_created).to be(true)
      end
    end
  end

  describe "Appliquer" do
    it "valeurs non vides sur la fiche, ligne effacée, journal sans valeurs" do
      arrive(card.merge(company: "Globex SA", salutation: "mr"))
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response).to have_http_status(:ok)
      with_tenant(acme) do
        expect(camille.reload.slice(:company, :salutation, :first_name)).to eq("company" => "Globex SA", "salutation" => "mr", "first_name" => "Camille")
        expect(VisitorCorrection.count).to eq(0)
      end
      expect(audit("visitor.correction_applied").after_data).to include("fields" => %w[salutation company], "reattached" => false)
      expect(audit("visitor.correction_applied").after.to_s).not_to include("Globex")
    end

    it "nom corrigé : passage, participation et tâches RATTACHÉS ensemble ; fiche de la borne retirée (sans historique)" do
      arrive(card.merge(last_name: "Exempla-Martin"))
      check_in = with_tenant(acme) { CheckIn.order(:id).last }
      kiosk_contact = with_tenant(acme) { check_in.visitor }
      with_tenant(acme) { Task.create!(visit: check_in.visit, visitor: kiosk_contact, label_i18n: { "fr" => "Casque" }) }
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response.parsed_body).to include("reattached" => true, "duplicate" => "removed")
      with_tenant(acme) do
        expect(check_in.reload.visitor).to eq(camille)
        expect(VisitVisitor.where(visit: check_in.visit).pluck(:visitor_id)).to eq([ camille.id ])
        expect(Task.where(visit: check_in.visit).pluck(:visitor_id)).to eq([ camille.id ])
        expect(Visitor.exists?(kiosk_contact.id)).to be(false)
        expect(camille.reload.last_name).to eq("Exempla-Martin")
      end
    end

    # Revue B5 : un passage LIÉ à la fiche créée par la borne n'est jamais déplacé ; les valeurs
    # seules sont appliquées, la fiche de la borne reste, marquée doublon possible.
    {
      "une signature" => ->(check_in, kiosk_contact) { create(:signature, visitor: kiosk_contact, check_in: check_in) },
      "une alerte de la liste" => ->(check_in, kiosk_contact) { create(:watchlist_alert, check_in: check_in, visitor: kiosk_contact) },
      "un badge" => ->(check_in, _) { create(:badge, check_in: check_in) },
      "une photo" => lambda do |check_in, _|
        check_in.photo.attach(io: StringIO.new(signature_png), filename: "photo.png", content_type: "image/png")
      end
    }.each do |link, make|
      it "passage lié par #{link} : NON déplacé, valeurs appliquées, fiche de la borne gardée et marquée" do
        arrive(card.merge(last_name: "Exempla-Martin"))
        check_in = with_tenant(acme) { CheckIn.order(:id).last }
        kiosk_contact = with_tenant(acme) { check_in.visitor }
        with_tenant(acme) { instance_exec(check_in, kiosk_contact, &make) }
        reception!
        post "/app/visitor_corrections/#{correction.public_id}/apply"
        expect(response.parsed_body).to include("reattached" => false, "duplicate" => "kept")
        with_tenant(acme) do
          expect(check_in.reload.visitor).to eq(kiosk_contact)
          expect(VisitVisitor.where(visit: check_in.visit).pluck(:visitor_id)).to eq([ kiosk_contact.id ])
          expect(camille.reload.last_name).to eq("Exempla-Martin")
          expect(kiosk_contact.reload.possible_duplicate_of).to eq(camille)
        end
      end
    end

    it "fiche de la borne gardée : marquée « doublon possible » au carnet" do
      arrive(card.merge(last_name: "Exempla-Martin"))
      kiosk_contact = with_tenant(acme) { CheckIn.order(:id).last.visitor }
      with_tenant(acme) { create(:signature, visitor: kiosk_contact, check_in: CheckIn.order(:id).last) }
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      get "/app/visitors", params: { q: "Exempla" }
      flags = response.parsed_body["visitors"].to_h { |v| [ v["public_id"], v["possible_duplicate"] ] }
      expect(flags).to include(kiosk_contact.public_id => true, camille.public_id => false)
    end

    # N2 (arbitrage de revue) : jeton retiré et passage sur une fiche B qui EXISTAIT : rien n'est rangé
    # sur A (données d'une autre personne) ; la proposition éventuelle vise B, la fiche du passage.
    it "passage sur une fiche B qui EXISTAIT : aucune proposition sur A, proposition sur B, A jamais renommé en B" do
      paul = with_tenant(acme) { create(:visitor, first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch", phone: "+41795550111") }
      arrive(card.merge(first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch", company: "Globex SA"))
      check_in = with_tenant(acme) { CheckIn.order(:id).last }
      with_tenant(acme) do
        expect(check_in.visitor).to eq(paul)
        expect(VisitorCorrection.where(visitor: camille)).to be_empty
        expect([ correction.visitor, correction.kiosk_contact_created ]).to eq([ paul, false ])
        expect(correction.proposed_changes.keys).not_to include("first_name", "last_name", "email")
      end
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response.parsed_body).to include("reattached" => false, "fields" => [ "company" ])
      with_tenant(acme) do
        expect(check_in.reload.visitor).to eq(paul)
        expect(paul.reload.company).to eq("Globex SA")
        expect(camille.reload.slice(:first_name, :last_name, :email, :phone, :company))
          .to eq("first_name" => "Camille", "last_name" => "Exempla", "email" => "camille.exempla@exemple.ch",
                 "phone" => "+41795550153", "company" => "Exempla Conseil")
      end
    end

    # Revue N4 : la fiche montrée (A) est préremplie ; ses valeurs renvoyées telles quelles ne sont ni proposées à B, ni
    # déclarées sur le passage de B (badge) : seuls les champs changés par rapport à A comptent.
    describe "fiche B existante, valeurs de A préremplies (N4)" do
      let!(:paul) do
        with_tenant(acme) do
          camille.update!(job_title: "Consultante")
          create(:visitor, first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch", salutation: "mr",
                           company: "Neutre SA", job_title: "Directeur")
        end
      end
      let(:as_paul) { card.merge(job_title: "Consultante", first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch") }

      it "valeurs de A non touchées : aucune proposition, rien de déclaré, le badge garde l'entreprise de B" do
        arrive(as_paul)
        with_tenant(acme) do
          check_in = CheckIn.order(:id).last
          expect(check_in.visitor).to eq(paul)
          expect(VisitorCorrection.count).to eq(0)
          expect(check_in.slice(:declared_salutation, :declared_company, :declared_job_title).values).to eq([ nil, nil, nil ])
          expect([ check_in.shown_company, check_in.shown_job_title, check_in.shown_salutation ]).to eq([ "Neutre SA", "Directeur", "mr" ])
        end
      end

      it "entreprise changée par la personne : seule cette ligne, proposée à B, déclarée sur son passage" do
        arrive(as_paul.merge(company: "Globex SA"))
        with_tenant(acme) do
          expect(correction.visitor).to eq(paul)
          expect(correction.proposed_changes).to eq("company" => [ "Neutre SA", "Globex SA" ])
          expect(CheckIn.order(:id).last.slice(:declared_company, :declared_job_title, :declared_salutation).values).to eq([ "Globex SA", nil, nil ])
        end
      end
    end

    # Revue N5 : une fiche ayant été montrée, la borne n'écrit jamais une fiche existante, pas même un champ vide.
    it "fiche B existante aux champs VIDES, valeurs de A non touchées : B inchangée en base, badge sans donnée de A" do
      paul = with_tenant(acme) do
        camille.update!(job_title: "Consultante")
        create(:visitor, first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch", salutation: nil, company: nil, job_title: nil)
      end
      arrive(card.merge(job_title: "Consultante", first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch"))
      with_tenant(acme) do
        check_in = CheckIn.order(:id).last
        expect(check_in.visitor).to eq(paul)
        expect(paul.reload.slice(:salutation, :company, :job_title).values).to eq([ nil, nil, nil ])
        expect([ check_in.shown_company, check_in.shown_job_title, check_in.shown_salutation ]).to eq([ nil, nil, nil ])
        expect(VisitorCorrection.count).to eq(0)
      end
    end

    # Revue N5, fiche C créée par la borne : prénom ET nom tous deux changés = une autre personne, les valeurs de A non
    # touchées ne valent rien (un obligatoire vidé est redemandé) ; un seul changé = A qui corrige son nom, C les garde.
    describe "fiche C créée par la borne (N5)" do
      it "prénom ET nom changés : C sans l'entreprise ni la civilité de A, badge sans donnée de A" do
        arrive(card.merge(first_name: "Jean", last_name: "Autre"))
        with_tenant(acme) do
          check_in = CheckIn.order(:id).last
          created = check_in.visitor
          expect(created).not_to eq(camille)
          expect(created.slice(:first_name, :last_name, :company, :salutation).values).to eq([ "Jean", "Autre", nil, nil ])
          expect([ check_in.shown_company, check_in.declared_company ]).to eq([ nil, nil ])
          expect(VisitorCorrection.count).to eq(0)
        end
      end

      it "prénom ET nom changés, entreprise obligatoire non touchée : la borne la redemande (422), rien d'enregistré" do
        with_tenant(acme) { visitor_type.form_fields.where(key: "company").update_all(requirement: "required") } # rubocop:disable Rails/SkipsModelValidations
        body = arrive(card.merge(first_name: "Jean", last_name: "Autre"), status: :unprocessable_content)
        expect(body.dig("fields", "company")).to be_present
        expect(body["other_person"]).to be(true)
        expect(with_tenant(acme) { Visitor.where(last_name: "Autre").count }).to eq(0)
      end

      # Revue N6 : collègue de la même entreprise ; au 422 « autre personne », la tablette oublie fiche et jeton ; le renvoi
      # part sans jeton et la valeur retapée, égale à celle de A, est acceptée (obligatoire et facultative).
      it "collègue, même entreprise obligatoire que A : 1er envoi 422 « autre personne », renvoi sans jeton 201 avec ses valeurs" do
        with_tenant(acme) do
          camille.update!(job_title: "Consultante")
          visitor_type.form_fields.where(key: "company").update_all(requirement: "required") # rubocop:disable Rails/SkipsModelValidations
        end
        colleague = { first_name: "Jean", last_name: "Autre", salutation: "mr" }
        body = arrive(card.merge(colleague).merge(job_title: "Consultante"), status: :unprocessable_content)
        expect([ body["other_person"], body["fields"].keys ]).to eq([ true, [ "company" ] ])
        walk_in(colleague.merge(company: "Exempla Conseil", job_title: "Consultante"))
        with_tenant(acme) do
          created = CheckIn.order(:id).last.visitor
          expect(created.slice(:company, :job_title, :salutation).values).to eq([ "Exempla Conseil", "Consultante", "mr" ])
          expect(CheckIn.where(visitor: created).sole.shown_company).to eq("Exempla Conseil")
          expect(camille.reload.slice(:first_name, :last_name).values).to eq(%w[Camille Exempla])
        end
      end

      it "nom seul changé (A qui corrige son nom) : C garde l'entreprise et la civilité préremplies" do
        arrive(card.merge(last_name: "Exempla-Martin"))
        with_tenant(acme) do
          created = CheckIn.order(:id).last.visitor
          expect(created).not_to eq(camille)
          expect(created.slice(:first_name, :last_name, :company, :salutation).values).to eq([ "Camille", "Exempla-Martin", "Exempla Conseil", "ms" ])
        end
      end
    end

    it "passage sur une fiche B qui EXISTAIT, rien de différent de B : aucune proposition du tout" do
      with_tenant(acme) { create(:visitor, first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch", company: "Exempla Conseil") }
      arrive(card.merge(first_name: "Paul", last_name: "Neutre", email: "paul.neutre@exemple.ch"))
      expect(with_tenant(acme) { VisitorCorrection.count }).to eq(0)
    end

    # Revue N1 : chaque ligne dit si « Appliquer » l'écrira, et sinon pourquoi ; sans ligne applicable, le serveur
    # refuse « Appliquer » (rien n'est dit « mis à jour ») ; le message nomme les champs réellement écrits.
    describe "ligne applicable ou non (N1)" do
      def lines
        reception!
        get "/app/visitor_corrections"
        response.parsed_body["corrections"].sole["changes"].to_h { |c| [ c["key"], c.slice("applicable", "reason") ] }
      end

      it "téléphone sans le droit : ligne non applicable, raison dite ; les autres applicables" do
        arrive(card.merge(company: "Globex SA", phone: "+41795550199"))
        allow_any_instance_of(VisitorCorrectionPolicy).to receive(:phone?).and_return(false) # rubocop:disable RSpec/AnyInstance
        expect(lines).to eq("company" => { "applicable" => true, "reason" => nil },
                            "phone" => { "applicable" => false, "reason" => "phone_not_allowed" })
        post "/app/visitor_corrections/#{correction.public_id}/apply"
        expect(response.parsed_body["fields"]).to eq([ "company" ])
        with_tenant(acme) { expect(camille.reload.phone).to eq("+41795550153") }
      end

      it "aucune ligne applicable : Appliquer refusé (409), proposition gardée, fiche intacte" do
        arrive(card.merge(phone: "+41795550199"))
        allow_any_instance_of(VisitorCorrectionPolicy).to receive(:phone?).and_return(false) # rubocop:disable RSpec/AnyInstance
        reception!
        post "/app/visitor_corrections/#{correction.public_id}/apply"
        expect(response).to have_http_status(:conflict)
        expect(response.parsed_body["error"]).to eq("nothing_applicable")
        with_tenant(acme) do
          expect(VisitorCorrection.count).to eq(1)
          expect(camille.reload.phone).to eq("+41795550153")
        end
      end

      it "ligne d'une autre fiche existante (proposition d'avant N2) : non applicable, raison « other_record »" do
        arrive(card.merge(last_name: "Exempla-Martin", company: "Globex SA"))
        with_tenant(acme) do
          paul = create(:visitor, first_name: "Paul", last_name: "Neutre")
          CheckIn.order(:id).last.update_columns(visitor_id: paul.id) # rubocop:disable Rails/SkipsModelValidations
          correction.update_columns(kiosk_contact_created: false) # rubocop:disable Rails/SkipsModelValidations
        end
        expect(lines).to eq("last_name" => { "applicable" => false, "reason" => "other_record" },
                                        "company" => { "applicable" => true, "reason" => nil })
        post "/app/visitor_corrections/#{correction.public_id}/apply"
        expect(response.parsed_body["fields"]).to eq([ "company" ])
        with_tenant(acme) { expect(camille.reload.last_name).to eq("Exempla") }
      end
    end

    it "deux passages ouverts en résulteraient : refus clair (409), rien d'écrit" do
      arrive(card.merge(last_name: "Exempla-Martin"))
      with_tenant(acme) do
        other = create(:visit, site: hall, status: "arrived")
        create(:visit_visitor, visit: other, visitor: camille, status: "arrived")
        create(:check_in, visit: other, visitor: camille, site: hall, arrived_at: 5.minutes.ago)
      end
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body["message"]).to include("départ")
      expect(with_tenant(acme) { [ VisitorCorrection.count, camille.reload.last_name ] }).to eq([ 1, "Exempla" ])
    end

    it "nom appliqué : liste de surveillance sur l'ANCIEN et le NOUVEAU nom (alertes sur ce passage)" do
      arrive(card.merge(company: "Globex SA", last_name: "Exempla"))
      with_tenant(acme) do
        create(:watchlist_entry, first_name: "Camille", last_name: "Exempla", company: nil)
        VisitorCorrection.sole.update!(proposed_changes: { "last_name" => [ "Exempla", "Interdite" ] })
        create(:watchlist_entry, first_name: "Camille", last_name: "Interdite", company: nil)
        WatchlistAlert.delete_all
      end
      reception!
      post "/app/visitor_corrections/#{correction_id = correction.public_id}/apply"
      expect(response).to have_http_status(:ok), correction_id
      alerts = with_tenant(acme) { WatchlistAlert.order(:id).map { |a| [ a.watchlist_entry.last_name, a.matched_on ] } }
      expect(alerts).to eq([ %w[Exempla card], %w[Interdite declared] ])
    end

    it "carnet personnel d'un hôte : la réception (lecture seule) ne la voit pas, son propriétaire l'applique" do
      arrive(card.merge(phone: "079 555 01 99", company: "Globex SA"))
      host = sign_in("d.favre")
      with_tenant(acme) { camille.update!(owner_user: host) }
      reset!
      sign_in("a.martin")
      get "/app/visitor_corrections"
      expect(response.parsed_body["corrections"]).to eq([])
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response).to have_http_status(:not_found)
      reset!
      sign_in("d.favre")
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response).to have_http_status(:ok)
      expect(with_tenant(acme) { camille.reload.phone }).to eq("+41795550199")
    end
  end

  # Décision sur l'accord SMS : la borne ne pose jamais l'accord SMS durable au « déjà venu ».
  describe "rappels par SMS demandés à la borne" do
    def consent = with_tenant(acme) { camille.reload.sms_consent_at }

    it "case cochée : fiche inchangée, ligne « rappels » dans la proposition ; Appliquer la pose (numéro joignable)" do
      arrive(card, sms_reminders: "true")
      expect(consent).to be_nil
      expect(correction.proposed_changes).to eq("sms_reminders" => [ nil, "requested" ])
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response).to have_http_status(:ok)
      expect(consent).to be_present
      expect(audit("visitor.correction_applied").after_data).to include("sms_reminders" => "granted")
      expect(audit("visit.sms_consent").after_data).to include("consent" => true, "via" => "back_office")
    end

    it "Appliquer sans numéro joignable sur la fiche : rien n'est posé" do
      arrive(card, sms_reminders: "true")
      with_tenant(acme) { camille.update_columns(phone: "123") } # rubocop:disable Rails/SkipsModelValidations -- numéro devenu injoignable
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(consent).to be_nil
      expect(audit("visitor.correction_applied").after_data).to include("sms_reminders" => "not_reachable")
    end

    it "Ignorer : aucun accord" do
      arrive(card, sms_reminders: "true")
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/ignore"
      expect(consent).to be_nil
    end

    it "case décochée (accord déjà donné) : RETRAIT immédiat, sans proposition" do
      with_tenant(acme) { camille.update!(sms_consent_at: 1.day.ago) }
      arrive(card, sms_reminders: "false")
      expect(consent).to be_nil
      expect(with_tenant(acme) { camille.reload.sms_consent_withdrawn_at }).to be_present
      expect(with_tenant(acme) { VisitorCorrection.count }).to eq(0)
    end

    it "jeton retiré (nom changé) : ni accord ni retrait sur la fiche montrée" do
      with_tenant(acme) { camille.update!(sms_consent_at: 1.day.ago) }
      arrive(card.merge(last_name: "Autre"), sms_reminders: "false")
      expect(consent).to be_present
      with_tenant(acme) { camille.update!(sms_consent_at: nil) }
      arrive(card.merge(last_name: "Autrement"), sms_reminders: "true")
      expect(consent).to be_nil
      expect(with_tenant(acme) { VisitorCorrection.all.map { |c| c.keys.include?("sms_reminders") } }).to all(be(false))
    end
  end

  describe "Ignorer, droits, isolation" do
    it "Ignorer : fiche intacte, ligne effacée, journal" do
      arrive(card.merge(company: "Globex SA"))
      reception!
      post "/app/visitor_corrections/#{correction.public_id}/ignore"
      expect(response).to have_http_status(:no_content)
      expect(with_tenant(acme) { [ VisitorCorrection.count, camille.reload.company ] }).to eq([ 0, "Exempla Conseil" ])
      expect(audit("visitor.correction_ignored").after_data).to include("fields" => %w[company])
    end

    it "un rôle sans droit sur le carnet ne voit ni n'applique rien" do
      arrive(card.merge(company: "Globex SA"))
      sign_in("c.rossi") # sécurité : visits.read_all seule
      get "/app/visitor_corrections"
      expect(response).to have_http_status(:forbidden)
      post "/app/visitor_corrections/#{correction.public_id}/apply"
      expect(response).to have_http_status(:not_found)
      expect(with_tenant(acme) { camille.reload.company }).to eq("Exempla Conseil")
    end

    it "jeton retiré (autre identité) : la proposition n'entre PAS dans l'export RGPD de la fiche montrée (m1)" do
      arrive(card.merge(last_name: "Exempla-Martin", company: "Globex SA"))
      expect(with_tenant(acme) { VisitorCorrection.count }).to eq(1)
      expect(with_tenant(acme) { DataSubject.new(camille).export[:corrections] }).to eq([])
    end

    it "expire avec la purge du passage ; l'effacement RGPD l'emporte ; l'export RGPD la porte" do
      arrive(card.merge(company: "Globex SA"))
      export = with_tenant(acme) { DataSubject.new(camille).export }
      expect(export[:corrections].sole[:changes]).to eq("company" => "Globex SA")
      with_tenant(acme) do
        CheckIn.where(visitor: camille).update_all(left_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
        DataSubject.new(camille.reload).erase!
        expect(VisitorCorrection.count).to eq(0)
      end
    end
  end
end
