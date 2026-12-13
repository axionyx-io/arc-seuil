# frozen_string_literal: true

module Journey
  # Part « journeys » de la publication de la tablette (V2-14 × V2-18, ADR-0031 et ADR-0032 ; contrat
  # contrat du jumeau et de la publication §2) : KioskPublication, seul planificateur, fige cette part avec les autres.
  #
  # - preview : LECTURE PURE (contrat du jumeau et de la publication §3, revue E6 B1) : le JSON que freeze! rendrait si on
  #   publiait maintenant ; brouillon inchangé = EXACTEMENT le JSON de la dernière version figée ; brouillon changé =
  #   { "version" => nil, "sha256" => empreinte du brouillon }. N'écrit rien (ni version, ni brouillon, ni journal).
  # - freeze! (et son alias snapshot, appelé par KioskPublication.publish!) : pour chaque type de l'entité, la version
  #   figée qui porte son brouillon (le brouillon est figé s'il diffère de la dernière version figée ; même empreinte :
  #   la version figée existante est reprise). Effet de bord assumé : figer crée une version en AJOUT SEUL (trigger
  #   journey_versions_no_update/_no_delete) ; si la publication échoue ensuite, cette version reste sans être servie.
  # - check : un brouillon refusé par le validateur (avec les champs du type) empêche la publication, message par type.
  # - served_now : lecture pure de ce que la tablette sert sans part figée (bascule n+1, publish_initial!).
  # - check_snapshot : relit une part déjà figée (retour arrière) avec les champs d'aujourd'hui.
  # - serve : rien à fusionner : KioskConfiguration sert déjà `journey` de chaque type depuis la même source publiée
  #   (Journey::Published, qui lit cette part), donc une seule lecture et aucune donnée en double dans /kiosk/state.
  module Part
    module_function

    def preview(site_tenant)
      with(site_tenant) do
        types = VisitorType.active.ordered.to_a.sort_by(&:public_id).to_h { |type| [ type.public_id, preview_entry(type) ] }
        { "types" => types }
      end
    end

    # Ce que freeze! rendrait pour ce type : la dernière version figée si le brouillon n'a pas changé (même JSON),
    # sinon version nil (elle n'existe pas encore) et l'empreinte du brouillon. Les erreurs relèvent de check.
    # Clés dans l'ordre de l'instantané canonique (KioskRelease.canonical, alphabétique) : même texte, octet pour octet.
    def preview_entry(type)
      sha = JourneyVersion.digest(JourneyVersion.current_document(type))
      latest = JourneyVersion.latest_frozen_for(type)
      version = latest.public_id if latest&.sha256 == sha
      entry(type, sha, version)
    end

    # Par type : parcours (empreinte, version figée) et ce que l'accueil affiche (ordre, nom par langue), figés ensemble ;
    # les champs du formulaire restent lus en direct.
    def entry(type, sha, version)
      { "name_i18n" => type.name_i18n.to_h.sort.to_h, "position" => type.position, "sha256" => sha, "version" => version }
    end

    # LECTURE PURE (contrat §3 sha 561d673c, décision Axionyx 03/12 01h28) : ce que la tablette sert AUJOURD'HUI sans
    # part figée, au format de freeze!, jamais le brouillon ; source de KioskPublication.publish_initial! (bascule n+1).
    # Sans part, Journey::Published sert Journey::Legacy.from(type) : une version figée de même empreinte (la v1 de la
    # reprise 20261202190214) est désignée ; sinon version nil, que Published.from_release écarte (repli sur Legacy.from,
    # même chemin servi). Rien n'est écrit.
    def served_now(site_tenant)
      with(site_tenant) do
        types = VisitorType.active.ordered.to_a.sort_by(&:public_id).to_h do |type|
          sha = JourneyVersion.digest(Legacy.from(type))
          frozen = JourneyVersion.frozen_versions.where(visitor_type_id: type.id, sha256: sha).order(number: :desc).first
          [ type.public_id, entry(type, sha, frozen&.public_id) ]
        end
        { "types" => types }
      end
    end

    # appelé par publish! du socle ; l'overview G3 doit appeler preview, contrat 23h03
    def snapshot(site_tenant) = freeze!(site_tenant)

    def freeze!(site_tenant)
      with(site_tenant) do
        types = VisitorType.active.ordered.to_a.sort_by(&:public_id).to_h do |type|
          version = frozen_for(type)
          [ type.public_id, entry(type, version.sha256, version.public_id) ]
        end
        { "types" => types }
      end
    end

    def check(site_tenant)
      with(site_tenant) do
        VisitorType.active.ordered.flat_map do |type|
          draft = JourneyVersion.drafts.find_by(visitor_type_id: type.id)
          next [] unless draft

          Validator.new(draft.document, fields: Validator.fields_for(type)).errors.map do |error|
            I18n.t("journey.check", type: type.name, message: Part.message(error))
          end
        end
      end
    end

    # Part déjà figée (retour arrière) relue avec les champs actuels de chaque type ; [] si republiable. Se lit dans
    # l'entité courante (le socle l'appelle sous la portée de l'entité) ; une version introuvable est signalée.
    def check_snapshot(part)
      Array(part.is_a?(Hash) ? part["types"] : nil).flat_map do |public_id, entry|
        type = VisitorType.find_by(public_id: public_id)
        next [] unless type # type effacé depuis (aucune publication ne le citait)

        version = JourneyVersion.frozen_versions.find_by(visitor_type_id: type.id, public_id: entry.to_h["version"])
        next [ I18n.t("journey.check", type: type.name, message: I18n.t("journey.errors.malformed")) ] unless version

        Validator.new(version.document, fields: Validator.fields_for(type)).errors.map do |error|
          I18n.t("journey.check", type: type.name, message: Part.message(error))
        end
      end
    end

    def serve(_part, _site_tenant) = {}

    # Phrase d'une erreur du validateur ({ key: "journey.errors.<code>", details: {…} }) dans la langue courante.
    def message(error)
      details = error[:details].to_h.transform_keys(&:to_sym)
      details[:step] = I18n.t("journey.steps.#{details[:step]}", default: details[:step].to_s) if details[:step]
      I18n.t(error[:key], **details, default: I18n.t("journey.errors.malformed"))
    end

    def frozen_for(type)
      latest = JourneyVersion.latest_frozen_for(type)
      draft = JourneyVersion.drafts.find_by(visitor_type_id: type.id)
      return latest if latest && (draft.nil? || draft.sha256 == latest.sha256)

      (draft || JourneyVersion.draft_for(type)).freeze!
    end

    # Aiguillages qui citent ce champ, dans le brouillon du type et dans chaque version servie aux sites de l'entité
    # (revue E6 j2) : [{ "source" => "draft" | "published", "step" => écran qui suit l'aiguillage }]. Lecture seule.
    def field_uses(type, key)
      documents = [ [ "draft", JourneyVersion.drafts.find_by(visitor_type_id: type.id)&.document ] ]
      SiteTenant.where(tenant_id: type.tenant_id).find_each do |site_tenant|
        served = KioskPublication.part(:journeys, site_tenant)&.dig("types", type.public_id, "version")
        version = served && JourneyVersion.frozen_versions.find_by(visitor_type_id: type.id, public_id: served)
        documents << [ "published", version.document ] if version
      end
      documents.flat_map { |source, document| branch_steps(document, key).map { |step| { "source" => source, "step" => step } } }.uniq
    end

    # Écran gardé par chaque aiguillage qui cite le champ : cible de la sortie par défaut (sans « when ») si c'est un
    # écran, sinon le premier écran atteint par une de ses sorties, sinon l'identifiant du nœud.
    def branch_steps(document, key)
      return [] unless document.is_a?(Hash)

      nodes = Array(document["nodes"]).select { |node| node.is_a?(Hash) }.index_by { |node| node["id"] }
      edges = Array(document["edges"]).select { |edge| edge.is_a?(Hash) }
      nodes.values.select { |node| node["kind"] == "branch" && node.dig("condition", "field") == key.to_s }.map do |node|
        out = edges.select { |edge| edge["from"] == node["id"] }.sort_by { |edge| edge.key?("when") ? 1 : 0 }
        out.filter_map { |edge| nodes[edge["to"]]&.then { |target| target["step"] if target["kind"] == "step" } }.first || node["id"]
      end
    end

    def with(site_tenant, &) = ActsAsTenant.with_tenant(site_tenant.tenant, &)
  end
end
