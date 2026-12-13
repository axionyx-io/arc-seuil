# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-05, ADM-14, V2-14 (E4/E5, revue Axionyx et décisions d'Axionyx du 02/12) :
# - un document est DÛ pour un visiteur reconnu (nom + e-mail, ou jeton) qui ne l'a jamais signé, l'a signé puis le
#   document a changé, ou dont la signature a expiré : exigé quel que soit le dessin, rendu par /kiosk/policies ;
# - ce que la tablette fait signer (/kiosk/policies) est exactement ce que l'arrivée exige et enregistre ;
# - les faits « déjà venu » et « document dû » sont calculés par le serveur et rendus à la tablette avec la réponse
#   d'identification : même document, même contexte, même chemin (épreuve commune kiosk_returning.json).
RSpec.describe "Kiosque : documents dus et faits du chemin servis à la tablette (V2-14)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:flow) { %w[identity host form policy summary] }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }
  let(:known) { { first_name: "Léa", last_name: "Habituée", email: "lea@globex.example" } }
  let(:avoiding) { Journey::Legacy.document_for(flow, [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ]) }
  let(:internal) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, validity_days: 365) } }
  let(:visitor_type) do
    internal
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "visitor").tap { |type| create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean") }
    end
  end
  let(:known_visitor) { with_tenant(acme) { create(:visitor, **known) } }

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  # Version publiée de la tablette (socle KioskPublication, ADR-0031) : brouillon enregistré puis publié (Journey::Part).
  def release(document)
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(document) }
    KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
  end

  # Jeton « returning » construit EXACTEMENT comme le lot A l'émet (QrToken.returning du lot A, kiosk_identification.rb) :
  # charge { id, t, exp, o: "returning" }, finalité :returning, chiffrée par Seuil::SealedToken(:qr), 15 minutes.
  # Indépendant de QrToken.returning de ce lot : si les deux formats divergent, ces exemples rougissent.
  def returning_token_as_lot_a(visitor, tenant: acme)
    Seuil::SealedToken.generate(:qr, { "id" => visitor.public_id, "t" => tenant.public_id, "exp" => 15.minutes.from_now.to_i, "o" => "returning" },
                                purpose: :returning)
  end

  def arrive(answers, identity: known, **extra)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: identity.merge(answers) }.merge(extra)
  end

  def listed(answers, identity: known)
    post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: identity, answers: answers }
    response.parsed_body["policies"]
  end

  def shown(list) = list.map { |p| { id: p["id"], version: p["version"] } }

  def recorded = with_tenant(acme) { Signature.where(check_in: CheckIn.order(:id).last).pluck(:policy_id).sort }

  def ids_of(*policies) = policies.map(&:id).sort

  # Ce que la tablette montre est exactement ce que le serveur exige (refus sans signature) et enregistre.
  def expect_screen_equals_server(answers, expected, identity: known)
    arrive(answers, identity: identity)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]).to include("signature")
    list = listed(answers, identity: identity)
    expect(list.pluck("id")).to match_array(expected.map(&:public_id))
    arrive(answers, identity: identity, signature: png, policies: shown(list))
    expect(response).to have_http_status(:created)
    expect(recorded).to eq(ids_of(*expected))
  end

  describe "document dû : les trois cas, sur un chemin sans étape « règlement »" do
    before { release(avoiding) }

    it "reconnu, document JAMAIS signé (ajouté au type depuis sa dernière visite) : refusé sans signature, document rendu" do
      known_visitor
      expect_screen_equals_server({ accompagne: "true" }, [ internal ])
    end

    it "reconnu, document signé puis changé : refusé sans signature, nouvelle version rendue" do
      with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 2.days.ago, expires_at: 1.year.from_now) }
      changed = with_tenant(acme) do
        internal.update_columns(active: false)
        create(:policy, kind: "internal", version: 2, active: true, validity_days: 365)
      end
      # Assemblage V2 (lot 3, décision Axionyx 02/12 21h52) : un règlement n'est en vigueur qu'une fois PUBLIÉ.
      KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
      expect_screen_equals_server({ accompagne: "true" }, [ changed ])
    end

    it "reconnu, signature expirée : refusé sans signature, document rendu" do
      with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 400.days.ago, expires_at: 1.day.ago) }
      expect_screen_equals_server({ accompagne: "true" }, [ internal ])
    end
  end

  describe "écran du règlement = documents exigés et enregistrés" do
    let(:privacy) { with_tenant(acme) { create(:policy, kind: "privacy", version: 1, active: true, validity_days: 365) } }

    it "une étape qui ne fait signer que le règlement intérieur ne montre pas l'accord de confidentialité actif du site" do
      privacy
      document = Journey::Legacy.document_for(flow, [])
      document["nodes"].find { |node| node["step"] == "policy" }["settings"] = { "documents" => [ "internal" ] }
      release(document)
      expect_screen_equals_server({ accompagne: "false" }, [ internal ], identity: { first_name: "Ina", last_name: "Connue" })
    end

    it "accord de confidentialité signé puis changé, sur l'autre voie du type : dû, donc rendu avec le règlement du chemin" do
      with_tenant(acme) { create(:signature, visitor: known_visitor, policy: privacy, signed_at: 2.days.ago, expires_at: 1.year.from_now) }
      privacy_v2 = with_tenant(acme) do
        privacy.update_columns(active: false)
        create(:policy, kind: "privacy", version: 2, active: true, validity_days: 365)
      end
      document = Journey::Legacy.document_for(%w[identity host form policy summary], [])
      document["nodes"].find { |node| node["step"] == "policy" }["settings"] = { "documents" => [ "internal" ] }
      document["nodes"] << { "id" => "who", "kind" => "branch", "condition" => { "source" => "answer", "field" => "accompagne" } }
      document["nodes"] << { "id" => "nda", "kind" => "step", "step" => "policy", "settings" => { "documents" => [ "privacy" ] } }
      document["edges"].map! { |edge| edge["from"] == "form" ? edge.merge("to" => "who") : edge }
      document["edges"] += [ { "from" => "who", "to" => "policy", "when" => { "equals" => true } }, { "from" => "who", "to" => "nda" },
                             { "from" => "nda", "to" => "summary" } ]
      release(document)
      expect_screen_equals_server({ accompagne: "true" }, [ internal, privacy_v2 ])
    end

    it "une liste montrée incomplète est refusée : la signature porte sur tout ce qui est exigé" do
      release(avoiding)
      known_visitor
      arrive({ accompagne: "false" }, signature: png, policies: [])
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("policy")
    end
  end

  describe "faits rendus à la tablette (épreuve commune kiosk_returning.json)" do
    let(:fixture) { JSON.parse(Rails.root.join("spec/fixtures/journeys/kiosk_returning.json").read) }

    def facts_for(identity, returning: nil)
      post "/kiosk/presence_check", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: identity, returning: returning }.compact
      expect(response).to have_http_status(:ok)
      response.parsed_body["facts"]
    end

    def came_before(visitor)
      with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: 3.days.ago, visitor_type: visitor_type)
        create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
      end
    end

    # Mise en place de chaque cas de l'épreuve, dans l'ordre du fichier (les échéances se suivent) ; rend l'identité tapée.
    def fixture_scenarios
      {
        "inconnu" => -> { { first_name: "Ina", last_name: "Connue", email: "ina@globex.example" } },
        "déjà venu, signature valable" => lambda {
          came_before(known_visitor)
          with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 2.days.ago, expires_at: 1.hour.from_now) }
          known
        },
        "déjà venu, signature expirée" => lambda {
          travel 2.hours # signatures en ajout seul (trigger) : l'échéance arrive, on ne la modifie pas
          known
        },
        "déjà venu, nom et e-mail tapés sans jeton" => lambda {
          travel_back
          came_before(known_visitor)
          with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 1.day.ago, expires_at: 1.year.from_now) }
          known
        },
        # Parcours exact du lot A : après « Est-ce bien vous ? », la tablette n'envoie que le jeton, aucune identité.
        "déjà venu, jeton seul sans identité (parcours du lot A)" => -> { {} },
        "reconnu, jamais venu, jamais signé" => lambda {
          with_tenant(acme) { create(:visitor, first_name: "Noé", last_name: "Nouveau", email: "noe@globex.example") }
          { first_name: "Noé", last_name: "Nouveau", email: "noe@globex.example" }
        }
      }
    end

    it "chaque scénario : faits du serveur = contexte de l'épreuve, et chemin rejoué par le serveur = chemin de l'épreuve" do
      release(fixture["document"])
      scenarios = fixture_scenarios
      fixture["cases"].each do |example|
        identity = scenarios.fetch(example["scenario"]).call
        # Preuve « déjà venu » de l'épreuve : le jeton du lot A (« proof » : "returning_token"), sinon rien.
        token = example["proof"] == "returning_token" ? returning_token_as_lot_a(known_visitor) : nil
        expect(facts_for(identity, returning: token)).to eq(example.dig("context", "facts")), example["scenario"]
        replay, = with_tenant(acme) do
          KioskArrival.replay_for(site: site, visitor_type: visitor_type, answers: identity.stringify_keys, returning: token && known_visitor)
        end
        expect(replay.steps).to eq(example["path"]), example["scenario"]
      end
    end

    it "un visiteur reconnu par le jeton « returning » du lot A suit le chemin « déjà venu » (sans règlement ni tâches)" do
      release(fixture["document"])
      came_before(known_visitor)
      with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 2.days.ago, expires_at: 1.year.from_now) }
      token = returning_token_as_lot_a(known_visitor)
      expect(facts_for(known, returning: token)).to eq("returning" => true, "policy_due" => false)
      arrive({}, returning: token)
      expect(response).to have_http_status(:created)
      with_tenant(acme) { expect(CheckIn.order(:id).last.skipped_screens).to contain_exactly("policy", "tasks") }
    end

    # Carte A × 14 : le jeton « returning » du lot A est la SEULE source du fait « déjà venu ».
    describe "le jeton « returning » du lot A, seule preuve de « déjà venu »" do
      before do
        release(fixture["document"])
        came_before(known_visitor)
        with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 2.days.ago, expires_at: 1.year.from_now) }
      end

      it "sans jeton, un passage passé et un nom + e-mail tapés ne font pas « déjà venu » ; l'arrivée suit le chemin entier" do
        expect(facts_for(known)).to eq("returning" => false, "policy_due" => false)
        arrive({})
        expect(response).to have_http_status(:created)
        # Chemin entier rejoué par le serveur : ni règlement ni tâches évités (avec le jeton : « policy », « tasks »).
        with_tenant(acme) { expect(Array(CheckIn.order(:id).last.skipped_screens)).to eq([]) }
      end

      # Parcours EXACT du lot A (contrôle A × 14 C14-2) : après l'e-mail et « Est-ce bien vous ? », la tablette n'envoie
      # AUCUNE identité (walkInIdentity vide) à /kiosk/presence_check, /kiosk/policies et à l'arrivée, seulement le jeton.
      it "jeton seul, sans identité tapée : « déjà venu », rien à re-signer, l'arrivée enregistre la fiche du jeton" do
        token = returning_token_as_lot_a(known_visitor)
        post "/kiosk/presence_check", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, returning: token }
        expect(response.parsed_body["facts"]).to eq("returning" => true, "policy_due" => false)
        post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, returning: token }
        expect(response.parsed_body["policies"]).to eq([])
        post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, returning: token,
                                           host: TenantDirectory.host_token("d.favre", acme), answers: {} }
        expect(response).to have_http_status(:created)
        with_tenant(acme) do
          check_in = CheckIn.order(:id).last
          expect(check_in.visitor).to eq(known_visitor)
          expect(check_in.skipped_screens).to contain_exactly("policy", "tasks")
          expect(Signature.where(check_in: check_in)).to be_empty
        end
      end

      it "jeton seul, règlement changé depuis sa signature : « déjà venu » et document dû, re-signé seulement lui" do
        internal_v2 = with_tenant(acme) do
          internal.update_columns(active: false)
          create(:policy, kind: "internal", version: 2, active: true, validity_days: 365)
        end
        # Assemblage V2 (lot 3, décision Axionyx 02/12 21h52) : un règlement n'est en vigueur qu'une fois PUBLIÉ.
        KioskPublication.publish!(site.site_tenant_for(acme), author: nil)
        token = returning_token_as_lot_a(known_visitor)
        post "/kiosk/presence_check", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, returning: token }
        expect(response.parsed_body["facts"]).to eq("returning" => true, "policy_due" => true)
        post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, returning: token }
        expect(response.parsed_body["policies"].pluck("id")).to eq([ internal_v2.public_id ])
      end

      it "jeton + identité tapée d'une AUTRE personne : le jeton ne prête rien (ni « déjà venu », ni la fiche)" do
        token = returning_token_as_lot_a(known_visitor)
        stranger = { first_name: "Ina", last_name: "Connue", email: "ina@globex.example" }
        expect(facts_for(stranger, returning: token)).to eq("returning" => false, "policy_due" => false)
        replay, form, strong = with_tenant(acme) do
          KioskArrival.replay_for(site: site, visitor_type: visitor_type, answers: stranger.stringify_keys, returning: known_visitor)
        end
        expect([ replay.facts["returning"], strong, form.identity["last_name"] ]).to eq([ false, nil, "Connue" ])
      end

      it "un jeton d'une AUTRE personne ne prête ni son chemin ni ses signatures" do
        other = with_tenant(acme) { create(:visitor, first_name: "Noé", last_name: "Autre", email: "noe@globex.example") }
        expect(facts_for(known, returning: returning_token_as_lot_a(other))).to eq("returning" => false, "policy_due" => false)
      end

      it "un jeton d'une autre entité, échu, d'une autre finalité ou falsifié ne vaut rien (aucune erreur rendue)" do
        globex = create(:tenant, :globex)
        expired = travel_to(16.minutes.ago) { returning_token_as_lot_a(known_visitor) }
        [ returning_token_as_lot_a(known_visitor, tenant: globex), expired,
          with_tenant(acme) { QrToken.arrival(create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type),
                                                                    visitor: known_visitor), origin: QrToken::INVITATION) },
          "falsifié" ].each_with_index do |token, index|
          expect(facts_for(known, returning: token)).to eq("returning" => false, "policy_due" => false), "jeton n° #{index}"
        end
      end

      it "émis par QrToken.returning de ce lot : même charge que le lot A, lu pareil" do
        token = with_tenant(acme) { QrToken.returning(known_visitor, origin: QrToken::RETURNING) }
        expect(facts_for(known, returning: token)).to eq("returning" => true, "policy_due" => false)
        payload = QrToken.verify!(token, :returning)
        expect([ payload.origin, payload.public_id ]).to eq([ "returning", known_visitor.public_id ])
      end
    end

    it "pré-annoncé : les faits viennent avec la réponse de l'identification par jeton" do
      release(fixture["document"])
      invited = with_tenant(acme) do
        create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type), visitor: known_visitor)
      end
      post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: with_tenant(acme) { QrToken.arrival(invited, origin: QrToken::INVITATION) } }
      expect(response.parsed_body["facts"]).to eq("returning" => false, "policy_due" => true)
      expect(response.body).not_to include(known_visitor.public_id)
    end
  end

  describe "tablette chargée avant la V2-14 (sans type envoyé à /kiosk/policies)" do
    it "pas d'erreur, jamais moins que ce que l'arrivée exige, et configuration à relire (config_stale)" do
      privacy = with_tenant(acme) { create(:policy, kind: "privacy", version: 1, active: true, validity_days: 365) }
      document = Journey::Legacy.document_for(flow, [])
      document["nodes"].find { |node| node["step"] == "policy" }["settings"] = { "documents" => [ "internal" ] }
      release(document)
      stranger = { first_name: "Ina", last_name: "Connue" }
      post "/kiosk/policies", params: { tenant: acme.public_id, identity: stranger }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["config_stale"]).to be(true)
      shown_old = response.parsed_body["policies"]
      required = listed({ accompagne: "false" }, identity: stranger)
      expect(shown_old.pluck("id")).to include(*required.pluck("id"))
      expect(shown_old.pluck("id")).to contain_exactly(internal.public_id, privacy.public_id)
      # L'arrivée avec la liste de l'ancienne tablette passe, et n'enregistre que ce qu'elle exige.
      arrive({ accompagne: "false" }, identity: stranger, signature: png, policies: shown(shown_old))
      expect(response).to have_http_status(:created)
      expect(recorded).to eq(ids_of(internal))
    end
  end

  describe "téléphone du visiteur (KIO-14) : mêmes faits à l'arrivée qu'à ses écrans" do
    def phone_headers
      url = nil
      allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
      post "/kiosk/remote"
      phone = open_session
      phone.get URI(url).request_uri
      [ phone, { "X-Seuil-Remote" => Rack::Utils.parse_query(URI(url).query)["token"] } ]
    end

    it "visiteur jamais reconnu depuis le téléphone : la voie dessinée décide, comme son écran du règlement" do
      with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 400.days.ago, expires_at: 1.day.ago) }
      release(avoiding)
      phone, headers = phone_headers
      phone.post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: known, answers: { accompagne: "true" } },
                                    headers: headers
      expect(phone.response.parsed_body["policies"]).to eq([])
      phone.post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                               answers: known.merge(accompagne: "true") }, headers: headers
      expect(phone.response).to have_http_status(:created)
      # À la tablette, le même visiteur est reconnu : la signature expirée est exigée.
      with_tenant(acme) { CheckIn.present.find_each { |check_in| ArrivalRecorder.depart!(check_in, origin: "desk") } }
      arrive({ accompagne: "true" })
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  # Décision Axionyx 02/12 22h00, point 1 (garde du 27/11, MEDIUM 2) : depuis le TÉLÉPHONE, jamais « déjà venu » ni de
  # dispense de signature ; le visiteur suit le chemin d'un NOUVEAU visiteur. Même règle dans PolicySigning (pending et
  # dispense), KioskArrival (garde) et Journey::Facts.
  describe "téléphone du visiteur (KIO-14) : jamais reconnu ni dispensé sur ce qu'il tape (jeton de visite : dispense gardée)" do
    def phone_headers
      url = nil
      allow(QrImage).to receive(:data_uri).and_wrap_original { |original, value| (url = value) && original.call(value) }
      post "/kiosk/remote"
      phone = open_session
      phone.get URI(url).request_uri
      [ phone, { "X-Seuil-Remote" => Rack::Utils.parse_query(URI(url).query)["token"] } ]
    end

    def walk_in(session, headers, **extra)
      session.post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                                 answers: known.merge(accompagne: "false") }.merge(extra), headers: headers
    end

    def came_before_and_signed
      with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: 3.days.ago, visitor_type: visitor_type)
        create(:check_in, visit: visit, visitor: known_visitor, site: site, arrived_at: 3.days.ago, left_at: 3.days.ago + 1.hour)
        create(:signature, visitor: known_visitor, policy: internal, signed_at: 2.days.ago, expires_at: 1.year.from_now)
      end
    end

    it "(1) visiteur connu avec une signature valable : règlement EXIGÉ depuis le téléphone, rendu par /kiosk/policies" do
      release(Journey::Legacy.document_for(flow, []))
      came_before_and_signed
      phone, headers = phone_headers
      walk_in(phone, headers)
      expect(phone.response).to have_http_status(:unprocessable_content)
      expect(phone.response.parsed_body["fields"]).to include("signature")
      phone.post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: known, answers: { accompagne: "false" } },
                                    headers: headers
      list = phone.response.parsed_body["policies"]
      expect(list.pluck("id")).to eq([ internal.public_id ])
      walk_in(phone, headers, signature: png, policies: shown(list))
      expect(phone.response).to have_http_status(:created)
      expect(recorded).to eq(ids_of(internal))
    end

    # Décision Axionyx 22h28 (format commun avec le lot A) : l'ORIGINE du jeton d'arrivée est scellée dans la charge
    # (QrToken « origin »). Depuis le téléphone, seule « invitation » dispense ; « name_search » ou un jeton émis avant
    # (sans origine) n'en donnent aucune, comme un nom ou un e-mail tapés. À la tablette, comportement 1.0 inchangé.
    # Jetons construits directement par QrToken : ces specs tiennent sans /kiosk/expected (supprimée par le lot A).
    describe "(1 bis) origine du jeton d'arrivée, même visiteur, même signature valable" do
      let(:visit_visitor) do
        with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type), visitor: known_visitor) }
      end
      let(:tokens) do
        with_tenant(acme) do
          expires = 15.minutes.from_now
          { invitation: QrToken.arrival(visit_visitor, origin: QrToken::INVITATION),
            name_search: QrToken.arrival(visit_visitor, expires_at: expires, origin: QrToken::NAME_SEARCH),
            # Jeton émis avant (sans origine) : charge scellée telle qu'elle était, QrToken n'en émet plus.
            legacy: Seuil::SealedToken.generate(:qr, { "id" => visit_visitor.public_id, "t" => acme.public_id, "exp" => expires.to_i,
                                                       "s" => visit_visitor.visit.scheduled_at.to_i }, purpose: :arrival) }
        end
      end

      before do
        release(Journey::Legacy.document_for(flow, []))
        came_before_and_signed
      end

      def policies_with(session, token, headers)
        session.post "/kiosk/policies", params: { tenant: acme.public_id, token: token }, headers: headers
        session.response.parsed_body["policies"].pluck("id")
      end

      def arrive_with(session, token, headers)
        session.post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }, headers: headers
        session.response
      end

      it "jeton d'invitation depuis le téléphone : dispense gardée (rien à signer, arrivée 201 sans signature)" do
        phone, headers = phone_headers
        expect(policies_with(phone, tokens[:invitation], headers)).to eq([])
        expect(arrive_with(phone, tokens[:invitation], headers)).to have_http_status(:created)
        expect(recorded).to eq([])
      end

      it "jeton de recherche par nom (name_search) depuis le téléphone : aucune dispense (règlement rendu, arrivée refusée)" do
        phone, headers = phone_headers
        expect(policies_with(phone, tokens[:name_search], headers)).to eq([ internal.public_id ])
        response = arrive_with(phone, tokens[:name_search], headers)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["fields"]).to include("signature")
      end

      it "jeton émis avant (sans origine) depuis le téléphone : aucune dispense" do
        phone, headers = phone_headers
        expect(policies_with(phone, tokens[:legacy], headers)).to eq([ internal.public_id ])
        expect(arrive_with(phone, tokens[:legacy], headers)).to have_http_status(:unprocessable_content)
      end

      it "non-régression à la tablette : un jeton de recherche par nom dispense comme en 1.0" do
        expect(policies_with(self, tokens[:name_search], {})).to eq([])
        expect(arrive_with(self, tokens[:name_search], {})).to have_http_status(:created)
        expect(recorded).to eq([])
      end

      it "nom et e-mail tapés depuis le téléphone (sans rendez-vous) : aucune dispense" do
        phone, headers = phone_headers
        phone.post "/kiosk/policies", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, identity: known, answers: { accompagne: "false" } },
                                      headers: headers
        expect(phone.response.parsed_body["policies"].pluck("id")).to eq([ internal.public_id ])
        walk_in(phone, headers)
        expect(phone.response).to have_http_status(:unprocessable_content)
      end

      it "l'origine n'apparaît jamais en clair (jeton scellé, réponse d'identification)" do
        phone, headers = phone_headers
        phone.post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: tokens[:invitation] }, headers: headers
        expect(phone.response.body).not_to include("invitation", "origin")
        expect(tokens.values.join).not_to include("invitation", "name_search", "origin")
      end
    end

    # Recherche par nom : route retirée par le lot A (V2 point 3), 404 partout (spec/requests/kiosk/employee_presences_spec.rb
    # et les specs du lot A) ; plus d'épreuve ici.

    it "(2) visiteur connu, déjà venu : faits returning false et chemin d'un nouveau visiteur" do
      fixture = JSON.parse(Rails.root.join("spec/fixtures/journeys/kiosk_returning.json").read)
      release(fixture["document"])
      came_before_and_signed
      newcomer = fixture["cases"].find { |example| example["scenario"] == "inconnu" }
      token = with_tenant(acme) do
        QrToken.arrival(create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type), visitor: known_visitor), origin: QrToken::INVITATION)
      end
      phone, headers = phone_headers
      phone.post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: token }, headers: headers
      expect(phone.response.parsed_body["facts"]).to eq(newcomer.dig("context", "facts"))
      replay, = with_tenant(acme) { KioskArrival.replay_for(site: site, visitor_type: visitor_type, answers: known.stringify_keys, remote: true) }
      expect(replay.steps).to eq(newcomer["path"])
      # Même avec la fiche du jeton « returning » du lot A : jamais depuis le téléphone (le jeton lui-même y est refusé
      # par KioskApp::ReturningParam).
      phone_replay, = with_tenant(acme) do
        Current.set(kiosk_remote: true) do
          KioskArrival.replay_for(site: site, visitor_type: visitor_type, answers: known.stringify_keys, remote: true, returning: known_visitor)
        end
      end
      expect(phone_replay.kiosk_facts).to eq(returning: false, policy_due: false)
      expect(phone_replay.steps).to eq(newcomer["path"])
      expect(Journey::Facts.due_kinds(site.site_tenant_for(acme), known_visitor, remote: true)).to eq([])
    end

    it "(3) non-régression : la même requête sans téléphone garde la reconnaissance et la dispense" do
      release(Journey::Legacy.document_for(flow, []))
      came_before_and_signed
      expect(listed({ accompagne: "false" })).to eq([])
      post "/kiosk/identification/confirm", params: { tenant: acme.public_id, ref: with_tenant(acme) {
        QrToken.arrival(create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type), visitor: known_visitor), origin: QrToken::INVITATION)
      } }
      # Jeton d'invitation : dispense gardée, mais « déjà venu » ne vient que du jeton « returning » (carte A × 14).
      expect(response.parsed_body["facts"]).to eq("returning" => false, "policy_due" => false)
      walk_in(self, {})
      expect(response).to have_http_status(:created)
      expect(recorded).to eq([])
    end
  end

  # Changement de comportement de la V2 (Q3, point 2, décision d'Axionyx ; CHANGELOG) : sur un type jamais modifié, la
  # règle « sauter le règlement si » ne dispense plus un visiteur reconnu dont la signature a expiré.
  it "type jamais modifié : une signature expirée est redemandée même quand la règle du type saute le règlement (Q3)" do
    with_tenant(acme) do
      visitor_type.reload.update!(flow_rules: [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ])
      create(:signature, visitor: known_visitor, policy: internal, signed_at: 400.days.ago, expires_at: 1.day.ago)
    end
    expect_screen_equals_server({ accompagne: "true" }, [ internal ])
  end
end
