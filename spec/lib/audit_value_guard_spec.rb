# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "fileutils"
require_relative "../support/audit_value_guard"

# Exigences couvertes : ADM-10 (Journal lisible : aucune valeur codée sans libellé FR/DE/EN), SECU-06.
# Garde systémique du contrôle d'Axionyx du 28/11, 19h48 : prédicat « valeur de type code » et résolution (portage de
# AuditLog.vue), sur des libellés d'essai (un dossier racine factice) pour ne dépendre d'aucun libellé réel.
RSpec.describe AuditValueGuard do
  let(:root) { Dir.mktmpdir }

  after do
    FileUtils.rm_rf(root)
    described_class.reset!
  end

  def write_locales(screen_values: {}, fields: {}, actors: {}, actions: {}, subjects: {}, only: %w[fr de en])
    described_class.reset!
    FileUtils.mkdir_p(File.join(root, "app/frontend/locales"))
    FileUtils.mkdir_p(File.join(root, "config/locales"))
    %w[fr de en].each do |l|
      ok = only.include?(l)
      audit = { "values" => ok ? screen_values : {}, "fields" => ok ? fields : {}, "actors" => ok ? actors : {},
                "kiosk_actor" => "Borne", "scope_values" => { "emergency" => "urgence" } }
      tree = { "app" => { "audit" => audit, "notifications" => { "templates" => { "visitor_mailer_invitation" => "Invitation" } } } }
      File.write(File.join(root, "app/frontend/locales/#{l}.json"), JSON.generate(tree))
      File.write(File.join(root, "config/locales/#{l}.yml"),
                 { l => { "audit_events" => { "actions" => ok ? actions : {}, "subjects" => ok ? subjects : {} } } }.to_yaml)
    end
  end

  describe ".code?" do
    it "reconnaît les codes et laisse passer nombres, dates, identifiants, empreintes et phrases" do
      codes = %w[paper json safety daily_passphrase fake-simulator api_token:acme roles.manage TimeoutError]
      not_codes = [ 3, "12", "2026-11-28", "2026-11-28T19:48:00Z", "0b8e1c3a-1f2e-4c5d-9a8b-7c6d5e4f3a2b",
                    "a3f5c2d1e4b6a7f8", "j***@acme.example", "Acme SA", "Règlement", "Safety", "", nil ]
      expect(codes.map { |v| described_class.code?(v) }).to all(be(true))
      expect(not_codes.map { |v| described_class.code?(v) }).to all(be(false))
    end
  end

  # V2-13 : un numéro de badge saisi par l'accueil (« a-12 », forme d'un code) est un
  # texte libre cité tel quel SOUS ses deux clés seulement ; la même valeur sous toute autre clé reste signalée.
  describe "numéro de badge (FREE_KEYS étroites)" do
    it "laisse « a-12 » sous badge_number et previous_badge_number, et le signale sous une autre clé" do
      write_locales(fields: { "badge_number" => "Numéro de badge", "previous_badge_number" => "Numéro précédent", "kind" => "Type" },
                    actions: { "badge_number_set" => "Numéro de badge saisi" }, subjects: { "check_in" => "Passage" })
      event = { "action" => "badge.number_set", "subject_type" => "CheckIn", "actor_kind" => "User", "actor" => "a.martin", "before" => nil,
                "after" => { "badge_number" => "a-12", "previous_badge_number" => "a-12", "kind" => "a-12" } }
      values = described_class.findings([ event ], root).select { |f| f[:type] == "value" }.map { |f| [ f[:key], f[:value] ] }
      expect(values).to eq([ [ "kind", "a-12" ] ])
    end
  end

  describe ".findings" do
    let(:event) do
      { "action" => "policy.updated", "subject_type" => "Policy", "actor_kind" => "User", "actor" => "a.martin",
        "before" => nil, "after" => { "kind" => "safety", "format" => "json", "rows" => 3, "active" => 1, "id" => "0b8e1c3a-1f2e-4c5d-9a8b-7c6d5e4f3a2b" } }
    end

    it "signale une valeur codée sans libellé dans UNE langue, et rien quand les trois la nomment" do
      labels = { screen_values: { "kind" => { "safety" => "Sécurité" }, "format" => { "json" => "JSON" } },
                 fields: { "kind" => "Type", "format" => "Format", "rows" => "Lignes", "active" => "Actif" },
                 actions: { "policy_updated" => "Règlement modifié" }, subjects: { "policy" => "Règlement" } }
      write_locales(**labels)
      expect(described_class.findings([ event ], root)).to eq([])

      write_locales(**labels, only: %w[fr de])
      types = described_class.findings([ event ], root).map { |f| [ f[:type], f[:key], f[:value], f[:locales] ] }
      expect(types).to include([ "value", "kind", "safety", [ "en" ] ], [ "value", "format", "json", [ "en" ] ],
                               [ "field", "rows", nil, [ "en" ] ], [ "export_action", "action", "policy.updated", [ "en" ] ],
                               [ "export_subject", "subject_type", "Policy", [ "en" ] ])
    end

    it "résout comme l'écran : tableau et couple from/to PAR leur clé, gabarits, permissions, portée, booléens 0/1, HTTP" do
      write_locales(screen_values: { "kind" => { "paper" => "Papier" }, "scopes" => { "read" => "lecture" } },
                    fields: { "kind" => "Type", "template" => "Modèle", "scope" => "Portée", "active" => "Actif", "scopes" => "Droits",
                              "permissions" => "Permissions", "reason" => "Motif", "error" => "Erreur" })
      e = event.merge("after" => { "kind" => { "from" => "paper", "to" => "paper" }, "template" => "visitor_mailer.invitation",
                                   "scope" => "emergency", "active" => 0, "scopes" => [ "read", "write" ],
                                   "permissions" => [ "roles.manage" ], "reason" => "http_502", "error" => "ArgumentError" })
      found = described_class.findings([ e ], root).select { |f| f[:type] == "value" }
      # Seuls manquent : « write » (aucun libellé) et la permission (app.permissions absent des libellés d'essai),
      # « Erreur HTTP » et « Erreur technique » (absents ici).
      expect(found.map { |f| [ f[:key], f[:value] ] }).to contain_exactly(
        [ "scopes[]", "write" ], [ "permissions[]", "roles.manage" ], [ "reason", "http_502" ], [ "error", "ArgumentError" ]
      )
    end

    it "exige un acteur : absent ou technique sans nom est une erreur ; compte, borne et échec de connexion passent" do
      write_locales(actors: { "retention" => "Conservation" })
      actors = [ [ "User", "a.martin", "visit.created" ], [ "Kiosk", "kiosk:0b8e1c3a-1f2e-4c5d-9a8b-7c6d5e4f3a2b", "visit.created" ],
                 [ "String", "a.martin", "session.login_failed" ], [ "String", "retention", "purge.executed" ],
                 [ "String", "mailer", "visit.created" ], [ nil, nil, "badge.failed" ] ]
      events = actors.map { |kind, actor, action| { "action" => action, "actor_kind" => kind, "actor" => actor } }
      raw = described_class.findings(events, root).select { |f| f[:type] == "actor" }.map { |f| f[:value] }
      # Sans acteur : « Système » exigé (absent des libellés d'essai) ; technique sans nom : erreur.
      expect(raw).to contain_exactly("mailer", nil)
    end

    it "attrape la purge de conservation : clés de compteurs sans libellé DE/EN ; la date limite est formatée" do
      write_locales(fields: { "invitations" => "Invitations", "kiosk_remote_sessions" => "Sessions", "cutoff" => "Date limite" }, only: %w[fr])
      e = { "action" => "purge.executed", "actor_kind" => "String", "actor" => "retention",
            "after" => { "invitations" => 0, "kiosk_remote_sessions" => 0, "cutoff" => "2025-11-28" } }
      found = described_class.findings([ e ], root).reject { |f| f[:type].start_with?("export", "actor") }
      expect(found.map { |f| [ f[:type], f[:key], f[:value], f[:locales] ] }).to contain_exactly(
        [ "field", "invitations", nil, %w[de en] ], [ "field", "kiosk_remote_sessions", nil, %w[de en] ], [ "field", "cutoff", nil, %w[de en] ]
      )
    end

    it "refuse « Système » écrit pendant une requête HTTP (acteur perdu), l'accepte hors requête (job)" do
      write_locales(actors: { "system" => "Système" })
      events = [ { "action" => "visit.created", "actor_kind" => nil, "actor" => "system", "context" => "request" },
                 { "action" => "wifi.issued", "actor_kind" => nil, "actor" => "system", "context" => "other" } ]
      raw = described_class.findings(events, root).select { |f| f[:type] == "actor" }
      expect(raw.map { |f| [ f[:value], f[:actions] ] }).to eq([ [ "system (requête)", [ "visit.created" ] ] ])
    end

    it "refuse un entier *_id dans la réponse de l'API et un DN dans le texte de l'export (G5 finale, 22h49)" do
      write_locales(actors: { "directory" => "Annuaire" }, actions: { "role_granted" => "x" })
      e = { "action" => "role.granted", "actor_kind" => "String", "actor" => "directory",
            "api" => { "after" => { "role_id" => 5, "nested" => { "user_id" => 7 } } },
            "csv" => [ "Rôle : Hôte · Groupe de l'annuaire : cn=Seuil-Hosts,ou=groups,dc=acme,dc=example" ] }
      found = described_class.findings([ e ], root).map { |f| [ f[:type], f[:key], f[:value] ] }
      expect(found).to include([ "api_id", "role_id", 5 ], [ "api_id", "user_id", 7 ],
                               [ "csv_dn", "csv", "cn=Seuil-Hosts,ou=groups,dc=acme,dc=example" ])
      clean = e.merge("api" => { "after" => { "role_id" => "Hôte" } }, "csv" => [ "Groupe de l'annuaire : Seuil-Hosts" ])
      expect(described_class.findings([ clean ], root).map { |f| f[:type] }).not_to include("api_id", "csv_dn")
    end

    it "laisse au serveur les clés propres à l'entité (rôle, demande de document, point, tâche)" do
      write_locales(fields: { "role" => "Rôle", "documents" => "Documents", "point" => "Point", "task" => "Tâche" })
      e = event.merge("after" => { "role" => "accueil_etendu", "documents" => [ "assurance" ], "point" => "parking", "task" => "t0" })
      expect(described_class.findings([ e ], root).select { |f| f[:type] == "value" }).to eq([])
    end

    it "laisse les clés libres justifiées (hôte saisi, domaine) et omet les identifiants internes" do
      write_locales(fields: { "host" => "Hôte", "domain" => "Domaine", "site" => "Site" })
      e = event.merge("after" => { "host" => "hooks.acme.example", "domain" => "acme.example", "site" => "0b8e1c3a-1f2e-4c5d-9a8b-7c6d5e4f3a2b" })
      expect(described_class.findings([ e ], root).select { |f| f[:type] == "value" }).to eq([])
    end
  end

  # V2-2 (point 2, CI de l'arbre public 1a12b2f du 12/12, étape ADM-10 rouge) : la correction de fiche proposée à la borne
  # et appliquée par l'accueil cite dans « fields » chaque champ de VisitorCorrection::KEYS ; chacun doit être nommé à
  # l'écran en FR, DE et EN avec les VRAIS libellés (job_title et salutation manquaient). Clés lues dans le modèle même,
  # pour qu'un champ ajouté plus tard soit couvert sans retoucher la spec.
  describe "libellés réels des champs de la correction de fiche (V2-2)" do
    let(:model_source) { File.read(File.join(described_class::ROOT, "app/models/visitor_correction.rb")) }
    let(:keys) do
      model_source[/^\s*KEYS = %w\[([^\]]+)\]/, 1].split + [ model_source[/^\s*SMS_REMINDERS = "([^"]+)"/, 1] ]
    end

    it "nomme chaque champ cité par kiosk.visitor_correction_proposed et visitor.correction_applied" do
      described_class.reset!
      expect(keys).to include("salutation", "job_title", "sms_reminders")
      events = %w[kiosk.visitor_correction_proposed visitor.correction_applied].map do |action|
        { "action" => action, "subject_type" => "Visitor", "actor_kind" => "User", "actor" => "a.martin", "before" => nil,
          "after" => { "correction" => "0b8e1c3a-1f2e-4c5d-9a8b-7c6d5e4f3a2b", "fields" => keys } }
      end
      missing = described_class.findings(events).select { |f| f[:type].to_s == "field" }.map { |f| [ f[:key], f[:locales] ] }
      expect(missing).to eq([])
    end
  end
end
