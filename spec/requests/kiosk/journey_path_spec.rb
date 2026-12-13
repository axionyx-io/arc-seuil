# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, ADM-14, KIO-05, REC-04, V2-14 (E4, ADR-0032) : le serveur rejoue le chemin du parcours
# SERVI (part « journeys » de la version publiée de la tablette ; sans elle, le parcours actuel du type, jamais une
# version figée périmée ni le brouillon) avec les réponses et les faits qu'il calcule ; la garde anti-saut tient ;
# un document à signer DÛ (déjà signé, puis changé ou expiré : fait policy_due, Q3) est exigé quel que soit le dessin,
# au kiosque, pour un pré-annoncé, pour un visiteur « déjà venu » et au poste d'accueil (contrôle E3, E-M1 et E-M2).
RSpec.describe "Kiosque : chemin du parcours servi rejoué à l'arrivée (V2-14, E4)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:flow) { %w[identity host form policy summary] }
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }
  let(:known) { { first_name: "Léa", last_name: "Accompagnée", email: "lea@globex.example" } }
  # Voie « accompagné » qui évite le règlement : dessinée dans le parcours, absente des règles en liste du type.
  let(:avoiding) { Journey::Legacy.document_for(flow, [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ]) }
  # Deux étapes « règlement » aux documents différents, une par réponse.
  let(:two_policies) do
    {
      "version" => 1,
      "nodes" => [
        { "id" => "start", "kind" => "start" }, { "id" => "identity", "kind" => "step", "step" => "identity" },
        { "id" => "host", "kind" => "step", "step" => "host" }, { "id" => "form", "kind" => "step", "step" => "form" },
        { "id" => "who", "kind" => "branch", "condition" => { "source" => "answer", "field" => "accompagne" } },
        { "id" => "rules_internal", "kind" => "step", "step" => "policy", "settings" => { "documents" => [ "internal" ] } },
        { "id" => "rules_safety", "kind" => "step", "step" => "policy", "settings" => { "documents" => [ "safety" ] } },
        { "id" => "summary", "kind" => "step", "step" => "summary" }, { "id" => "end", "kind" => "end" }
      ],
      "edges" => [
        { "from" => "start", "to" => "identity" }, { "from" => "identity", "to" => "host" }, { "from" => "host", "to" => "form" },
        { "from" => "form", "to" => "who" }, { "from" => "who", "to" => "rules_internal", "when" => { "equals" => true } },
        { "from" => "who", "to" => "rules_safety" }, { "from" => "rules_internal", "to" => "summary" },
        { "from" => "rules_safety", "to" => "summary" }, { "from" => "summary", "to" => "end" }
      ]
    }
  end
  let(:internal) { with_tenant(acme) { create(:policy, kind: "internal", version: 1, active: true, validity_days: 365) } }
  let(:visitor_type) do
    internal
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "visitor").tap { |type| create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean") }
    end
  end

  before do
    map_groups!(acme)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
  end

  def site_tenant = site.site_tenant_for(acme)

  # Version publiée de la tablette (socle KioskPublication, ADR-0031) : le brouillon est enregistré puis publié ; la part
  # « journeys » désigne la version figée de chaque type par public_id et empreinte (Journey::Part).
  def release(document)
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(document) }
    KioskPublication.publish!(site_tenant, author: nil)
    with_tenant(acme) { JourneyVersion.latest_frozen_for(visitor_type) }
  end

  def arrive(answers, identity: { first_name: "Léa", last_name: "Accompagnée" }, **extra)
    post "/kiosk/check_ins", params: { tenant: acme.public_id, visitor_type: visitor_type.public_id, host: TenantDirectory.host_token("d.favre", acme),
                                       answers: identity.merge(answers) }.merge(extra)
  end

  def known_visitor = @known_visitor ||= with_tenant(acme) { create(:visitor, **known) }

  def shown(*policies) = policies.map { |p| { id: p.public_id, version: p.version } }

  # Visiteur reconnu (nom + e-mail) qui a signé la version 1 du règlement `kind`, remplacé depuis par une version 2.
  def signed_then_changed(kind)
    with_tenant(acme) do
      visitor = known_visitor
      old = Policy.find_by(kind: kind, active: true) || create(:policy, kind: kind, version: 1, active: true)
      create(:signature, visitor: visitor, policy: old, policy_version: old.version, signed_at: 2.days.ago, expires_at: 1.year.from_now)
      old.update_columns(active: false)
      create(:policy, kind: kind, version: old.version + 1, active: true, validity_days: 365)
    end
  end

  describe "source servie" do
    it "suit la version publiée : la voie qui évite le règlement dispense de signer, et le passage dit quelle version" do
      version = release(avoiding)
      arrive({ accompagne: "true" })
      expect(response).to have_http_status(:created)
      with_tenant(acme) do
        expect(Signature.count).to eq(0)
        expect(CheckIn.sole.skipped_screens).to eq([ "policy" ])
        expect(CheckIn.sole.journey_version_id).to eq(version.id)
      end
    end

    it "refuse un client qui saute le règlement quand le chemin publié le comporte (garde anti-saut)" do
      release(avoiding)
      arrive({ accompagne: "false" })
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("signature")
      expect(with_tenant(acme) { CheckIn.count }).to eq(0)
    end

    it "ignore une part publiée dont l'empreinte ne correspond pas à la version désignée (parcours actuel du type)" do
      version = release(avoiding)
      allow(KioskPublication).to receive(:part).and_return({ "types" => { visitor_type.public_id => { "version" => version.public_id, "sha256" => "0" * 64 } } })
      arrive({ accompagne: "true" })
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("signature")
    end

    it "ne lit jamais le brouillon : un brouillon qui évite le règlement ne dispense de rien" do
      with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(avoiding) }
      arrive({ accompagne: "true" })
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("signature")
      expect(with_tenant(acme) { CheckIn.count }).to eq(0)
    end

    it "sans version publiée, lit le parcours ACTUEL du type, jamais une version figée périmée (E-M1 b)" do
      with_tenant(acme) { JourneyVersion.draft_for(visitor_type).freeze! } # reprise : version 1 figée, sans règle
      with_tenant(acme) { visitor_type.reload.update!(flow_rules: [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ]) }
      arrive({ accompagne: "true" })
      expect(response).to have_http_status(:created)
      with_tenant(acme) { expect(CheckIn.sole).to have_attributes(skipped_screens: [ "policy" ], journey_version_id: nil) }
    end

    it "un écran retiré du parcours actuel n'est plus exigé, même si la version figée le comportait (E-M1 b)" do
      with_tenant(acme) { JourneyVersion.draft_for(visitor_type).freeze! }
      with_tenant(acme) { visitor_type.reload.update!(flow: %w[identity host form summary]) }
      arrive({ accompagne: "false" })
      expect(response).to have_http_status(:created)
    end
  end

  describe "document dû (E-M2, Q3 / KIO-05)" do
    it "visiteur inconnu (ni fiche au même nom et e-mail) : la voie qui évite le règlement dispense de signer" do
      release(avoiding)
      arrive({ accompagne: "true" }, identity: known)
      expect(response).to have_http_status(:created)
    end

    it "visiteur reconnu dont toutes les signatures sont valables : la voie qui évite le règlement dispense de signer" do
      visitor_type
      with_tenant(acme) { create(:signature, visitor: known_visitor, policy: internal, signed_at: 2.days.ago, expires_at: 1.year.from_now) }
      release(avoiding)
      arrive({ accompagne: "true" }, identity: known)
      expect(response).to have_http_status(:created)
      with_tenant(acme) { expect(Signature.where(check_in: CheckIn.sole).count).to eq(0) }
    end

    it "« déjà venu » dont le règlement a changé : signature exigée sur la voie qui l'évite, acceptée une fois signée" do
      visitor_type
      changed = signed_then_changed("internal")
      release(avoiding)
      arrive({ accompagne: "true" }, identity: known)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("signature")
      arrive({ accompagne: "true" }, identity: known, signature: png, policies: shown(changed))
      expect(response).to have_http_status(:created)
      with_tenant(acme) { expect(Signature.where(policy: changed).count).to eq(1) }
    end

    it "plusieurs étapes « règlement » aux documents différents : exige les documents du chemin ET les documents dus" do
      visitor_type
      safety_v2 = signed_then_changed("safety") # document dû, sur l'autre voie seulement
      release(two_policies)
      # Inconnu, voie « interne » : seul le règlement interne est exigé (le document de sécurité n'est pas sur son chemin).
      arrive({ accompagne: "true" }, identity: { first_name: "Inconnu", last_name: "Accompagné" }, signature: png, policies: shown(internal))
      expect(response).to have_http_status(:created)
      with_tenant(acme) { expect(Signature.where(check_in: CheckIn.sole).joins(:policy).pluck("policies.kind")).to eq([ "internal" ]) }
      # Reconnu dont la sécurité a changé, même voie : interne seul refusé, interne + sécurité accepté.
      arrive({ accompagne: "true" }, identity: known, signature: png, policies: shown(internal))
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("policy")
      arrive({ accompagne: "true" }, identity: known, signature: png, policies: shown(internal, safety_v2))
      expect(response).to have_http_status(:created)
    end

    it "pré-annoncé dont le règlement a changé : exigé même si un aiguillage « attendu » l'évite" do
      visitor_type
      changed = signed_then_changed("internal")
      document = Journey::Legacy.document_for(flow, [])
      document["nodes"] << { "id" => "expected", "kind" => "branch", "condition" => { "source" => "fact", "fact" => "announced" } }
      document["edges"].map! { |edge| edge["from"] == "form" ? edge.merge("to" => "expected") : edge }
      document["edges"] += [ { "from" => "expected", "to" => "summary", "when" => { "equals" => true } }, { "from" => "expected", "to" => "policy" } ]
      release(document)
      invited = with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type)
        create(:visit_visitor, visit: visit, visitor: known_visitor)
      end
      token = with_tenant(acme) { QrToken.arrival(invited, origin: QrToken::INVITATION) }
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("signature")
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token, signature: png, policies: shown(changed) }
      expect(response).to have_http_status(:created)
    end

    it "pré-annoncé qui n'a JAMAIS signé : exigé même si l'aiguillage « attendu » l'évite, document rendu à l'écran (KIO-05)" do
      visitor_type
      document = Journey::Legacy.document_for(flow, [])
      document["nodes"] << { "id" => "expected", "kind" => "branch", "condition" => { "source" => "fact", "fact" => "announced" } }
      document["edges"].map! { |edge| edge["from"] == "form" ? edge.merge("to" => "expected") : edge }
      document["edges"] += [ { "from" => "expected", "to" => "summary", "when" => { "equals" => true } }, { "from" => "expected", "to" => "policy" } ]
      release(document)
      invited = with_tenant(acme) do
        visit = create(:visit, site: site, scheduled_at: Time.current, visitor_type: visitor_type)
        create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Pierre", last_name: "Attendu"))
      end
      token = with_tenant(acme) { QrToken.arrival(invited, origin: QrToken::INVITATION) }
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["fields"]).to include("signature")
      post "/kiosk/policies", params: { tenant: acme.public_id, token: token }
      expect(response.parsed_body["policies"].pluck("id")).to eq([ internal.public_id ])
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: token, signature: png, policies: shown(internal) }
      expect(response).to have_http_status(:created)
      with_tenant(acme) { expect(Signature.where(check_in: CheckIn.sole).pluck(:policy_id)).to eq([ internal.id ]) }
    end
  end

  describe "poste d'accueil (REC-04)" do
    it "exige au visiteur reconnu le document dû, même si le parcours a une voie qui l'évite" do
      visitor_type
      changed = signed_then_changed("internal")
      release(avoiding)
      with_tenant(acme) do
        desk = DeskCheckIn.new(site: site)
        expect { desk.walk_in!(visitor_type: visitor_type, answers: known.stringify_keys.merge("accompagne" => "true"), host_login: "d.favre") }
          .to raise_error(DeskCheckIn::PolicyRequired) { |error| expect(error.policies).to eq([ changed ]) }
      end
    end

    it "n'exige pas un document que le type ne fait jamais signer, même dû par une autre visite (documents du type)" do
      visitor_type
      signed_then_changed("safety")
      document = Journey::Legacy.document_for(flow, [])
      document["nodes"].find { |node| node["step"] == "policy" }["settings"] = { "documents" => [ "internal" ] }
      release(document)
      with_tenant(acme) do
        desk = DeskCheckIn.new(site: site)
        expect { desk.walk_in!(visitor_type: visitor_type, answers: known.stringify_keys, host_login: "d.favre") }
          .to raise_error(DeskCheckIn::PolicyRequired) { |error| expect(error.policies).to eq([ internal ]) }
      end
    end
  end

  it "plus aucun service n'interroge VisitorType#screen? ni #skipped_screens (chemin servi seulement)" do
    callers = Dir[Rails.root.join("app/{services,controllers,jobs,models}/**/*.rb")].reject { |file| file.end_with?("models/visitor_type.rb") }
    expect(callers.select { |file| File.read(file).match?(/\.screen\?\(|\.skipped_screens\(|\.screen_active\?\(/) }).to eq([])
  end
end
