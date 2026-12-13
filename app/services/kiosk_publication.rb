# frozen_string_literal: true

# Publication de la tablette (point 18 de la V2, ADR-0031 ; contrat partagé contrat du jumeau et de la publication) : UN SEUL
# planificateur pour tout ce que la tablette affiche. Chaque lot déclare sa « part » :
#
#   KioskPublication.register(:journeys, JourneysPart)
#   # JourneysPart.snapshot(site_tenant) -> Hash   brouillon figé (déterministe, sans donnée personnelle)
#   # JourneysPart.serve(part, site_tenant) -> Hash ce que la tablette reçoit (fusionné dans l'entité de /kiosk/state)
#   # JourneysPart.check(site_tenant) -> [String]   [] si publiable, sinon des messages
#
# et lit `KioskPublication.part(:journeys, site_tenant)` là où il lisait sa donnée en direct pour la tablette (nil :
# aucune version publiée, lecture directe — toléré en développement seulement, décision G1 d'Axionyx).
#
# Version du VISITEUR : la tablette envoie l'identifiant public de la version qu'elle affiche (en-tête X-Seuil-Release) ;
# il est retenu s'il désigne la version effective, ou la précédente remplacée depuis moins de PREVIOUS_GRACE ; sinon la
# version effective. Un parcours commencé avant une publication est ainsi validé sur ce que le visiteur a vu.
module KioskPublication
  HEADER = "X-Seuil-Release"
  # Valeur de l'en-tête d'une tablette qui n'a encore reçu aucune version (contrôle de code m2).
  NO_RELEASE = "none"
  # Journal : publication immédiate ou arrivée à son heure ; programmation remplacée par une nouvelle ou annulée.
  # initial : n°1 de bascule (aucune version en service) ; completed : version en service complétée des parts manquantes.
  ORIGINS = %w[now schedule restore initial completed].freeze
  CANCEL_REASONS = %w[replaced cancelled].freeze
  # Motif d'une n°1 figée par le gel paresseux du lot 3 (décision Axionyx 07/12 20h00, point 13) : enregistrer les entrées
  # d'un site PARTAGÉ fige la n°1 de chaque entité du site, l'autre comprise ; le journal de chacune le dit.
  INITIAL_REASONS = %w[shared_site].freeze

  Unpublishable = Class.new(StandardError) do
    attr_reader :problems

    def initialize(problems)
      @problems = problems
      super("publication refusée : #{problems.values.flatten.join(' ; ')}")
    end
  end
  NotScheduled = Class.new(StandardError)
  # Retour arrière refusé : version jamais servie (annulée, encore programmée) ou déjà celle des tablettes.
  NotRestorable = Class.new(StandardError)

  @parts = {}

  class << self
    # Contrat des parts (décision Axionyx 23h03, contrat du jumeau et de la publication §3) : preview (lecture pure), freeze!
    # (écriture, à la publication seulement), serve, check. Transition : `snapshot` seul tient lieu de freeze!.
    def register(key, part)
      # served_now : ce que la tablette sert SANS cette part figée (lecture directe d'avant), seule source d'une part
      # manquante complétée par publish_initial! ; jamais le brouillon.
      %i[preview serve check served_now].each do |method|
        raise ArgumentError, "part #{key} : méthode #{method} absente" unless part.respond_to?(method)
      end
      unless part.respond_to?(:freeze!) || part.respond_to?(:snapshot)
        raise ArgumentError, "part #{key} : méthode freeze! absente"
      end
      @parts = @parts.merge(key.to_sym => part).freeze
    end

    # Pour les specs : retire une part déclarée (jamais en production).
    def unregister(key)
      @parts = @parts.except(key.to_sym).freeze
    end

    def parts
      @parts
    end

    def registered?(key)
      @parts.key?(key.to_sym)
    end

    # Instantané FIGÉ du brouillon de toutes les parts (ÉCRITURE : versions des parts, journal) — seulement depuis
    # publish!, sous verrou, après check.
    def freeze_snapshot!(site_tenant)
      { "schema" => KioskRelease::SCHEMA,
        # Contrat des parts §3 : freeze! (appelé seulement ici, sous le verrou de publish!) ; snapshot pour les parts d'avant.
        "parts" => @parts.to_h { |key, part| [ key.to_s, part.respond_to?(:freeze!) ? part.freeze!(site_tenant) : part.snapshot(site_tenant) ] } }
    end

    # Aperçu du brouillon (LECTURE PURE : overview du Studio, tablette jumelle). Une part qui échoue n'est jamais un 500 :
    # son échec est rendu comme une donnée ({ snapshot:, failed: { part => message } }) ; l'instantané est alors nil.
    def preview(site_tenant)
      failed = {}
      parts = @parts.to_h do |key, part|
        [ key.to_s, part.preview(site_tenant) ]
      rescue StandardError => e
        failed[key] = failure_message(key, e)
        [ key.to_s, nil ]
      end
      { snapshot: failed.empty? ? { "schema" => KioskRelease::SCHEMA, "parts" => parts } : nil, failed: failed }
    end

    # Problèmes qui empêchent la publication, par part ({} si publiable). Lecture pure ; une part dont le contrôle
    # échoue est non publiable, avec un message lisible (jamais un 500).
    def problems(site_tenant)
      @parts.to_h do |key, part|
        [ key, Array(part.check(site_tenant)) ]
      rescue StandardError => e
        [ key, [ failure_message(key, e) ] ]
      end.reject { |_, list| list.empty? }
    end

    # Message sans détail technique ni donnée (la classe d'erreur va au journal applicatif seulement).
    def failure_message(key, error)
      Rails.logger.warn("kiosk_publication part=#{key} error=#{error.class}")
      I18n.t("kiosk_publication.part_failed", part: key)
    end

    # Version n°1 = la tablette EN SERVICE (décision Axionyx 23h46, MAJEUR du regeste) : figée depuis les réglages
    # actuels, sans contrôle (c'est déjà ce que voient les visiteurs : aucun changement visible), journalisée
    # origin=initial. Appelée par la migration de bascule pour toute entité sur tout site, puis AVANT tout enregistrement
    # qui changerait l'apparence d'une entité encore sans version : enregistrer n'agit alors plus sans publier.
    # Idempotente (rien si une version existe déjà). strict: false (enregistrement d'un réglage) : un échec est consigné
    # et n'empêche pas l'enregistrement ; la migration, elle, échoue.
    #
    # Regeste f64f18b8 (point 4, Axionyx 23h51) : une version en vigueur qui ne porte pas TOUTES les parts déclarées
    # (publiée avant qu'une part soit branchée : apparence, parcours, textes) laisserait lire ces parts en direct. Elle est
    # alors complétée : nouvelle version n+1 = parts déjà figées, telles quelles, + parts manquantes figées depuis
    # l'existant (aucun changement visible), journalisée origin=initial.
    def publish_initial!(site_tenant, now: Time.current, strict: true, reason: nil)
      scoped(site_tenant) do
        KioskRelease.transaction do
          site_tenant.lock!
          promote_due!(site_tenant.site, now: now)
          effective = KioskRelease.effective(site_tenant.site, at: now)
          missing = @parts.keys.map(&:to_s) - (effective&.snapshot&.dig("parts")&.keys || [])
          # Part apparence figée AVANT les fichiers figés (socle G, sans « assets ») : la tablette servait le logo et le fond
          # de la FICHE en direct, sans « Publier » (revue Axionyx de d89f56db, 08/12). Elle est complétée aussi, avec
          # les fichiers servis à cet instant (aucun changement visible), rattachés par keep_files!.
          appearance = effective&.snapshot&.dig("parts", "appearance")
          without_assets = appearance.is_a?(Hash) && !appearance.key?("assets") && @parts.key?(:appearance)
          next nil if effective && missing.empty? && !without_assets
          # Rien en service (aucune version, ou seulement une programmée à venir) : la n°1 fige l'existant tout de suite ; une
          # programmée garde son heure et ne prend effet qu'à celle-ci.
          # Décision Axionyx 01h28 (revue 99e33792) : une part manquante est figée depuis ce que la tablette SERT à cet
          # instant, jamais depuis le brouillon (une mise en page ou un parcours en brouillon ne passe pas sans « Publier »).
          served = missing.to_h { |key| [ key, @parts.fetch(key.to_sym).served_now(site_tenant) ] }
          parts = (effective&.snapshot&.dig("parts") || {}).merge(served)
          parts["appearance"] = appearance.merge("assets" => @parts[:appearance].assets_of(site_tenant)) if without_assets
          release = KioskRelease.create!(site: site_tenant.site, number: next_number(site_tenant.site),
                                         snapshot: { "schema" => KioskRelease::SCHEMA, "parts" => parts },
                                         author: nil, state: "published", publish_at: now, published_at: now)
          keep_files!(release, site_tenant, source: effective)
          supersede_older!(release)
          # Au nom de qui enregistre ; « système » seulement sans utilisateur (migration, tâche) : DECISIONS 03/12 06h14.
          raise ArgumentError, "motif inconnu" if reason && INITIAL_REASONS.exclude?(reason)

          audit("kiosk_release.published", release, actor: Current.actor,
                                                    extra: { "origin" => effective ? "completed" : "initial", "reason" => reason })
          release
        end
      end
    rescue StandardError => e
      raise if strict

      Rails.logger.warn("kiosk_publication initial site_tenant=#{site_tenant.id} error=#{e.class}")
      nil
    end

    # Problèmes d'un instantané déjà publié, avant de le republier (retour arrière, revue f1 du 02/12) : chaque part qui
    # sait relire son instantané (check_snapshot) le contrôle avec les règles d'AUJOURD'HUI ; une part sans contrôle
    # d'instantané n'en ajoute pas.
    def snapshot_problems(snapshot)
      @parts.to_h do |key, part|
        stored = snapshot.dig("parts", key.to_s)
        [ key, stored && part.respond_to?(:check_snapshot) ? Array(part.check_snapshot(stored)) : [] ]
      rescue StandardError => e
        [ key, [ failure_message(key, e) ] ] # recontrôle eae464db : une exception est une donnée, jamais un 500
      end.reject { |_, list| list.empty? }
    end

    # Version servie à ce visiteur (voir l'en-tête du module), ou nil.
    # Toute version REMPLACÉE depuis moins de PREVIOUS_GRACE reste acceptée (contrôle de code M2 : deux publications
    # rapprochées ne coupent pas un parcours commencé sur l'avant-dernière).
    # Studio (démo V2 du 07/12, décision Axionyx 16h29) : la version en service est encore la n°1 figée depuis l'accueil
    # d'avant le Studio (part apparence « as_before ») et personne n'a rien enregistré depuis : aucun brouillon de mise en
    # page, couleurs et fichiers servis inchangés, autres parts identiques. Le brouillon lu par le Studio (fabriqué depuis
    # le thème) n'a alors jamais la même empreinte que la n°1, sans qu'aucun geste humain ne l'ait modifié : l'écran le dit
    # « proposé, non encore publié », jamais « modifié ». Lecture pure.
    def untouched_since_initial?(site_tenant, release, snapshot)
      published = release&.snapshot&.dig("parts")
      appearance = @parts[:appearance]
      part = published.is_a?(Hash) && published["appearance"]
      return false unless appearance && part.is_a?(Hash) && appearance.as_before?(part)

      draft = snapshot.is_a?(Hash) ? snapshot["parts"].to_h : {}
      scoped(site_tenant) do
        !KioskLayout.exists?(site: site_tenant.site) &&
          JSON.parse(appearance.served_now(site_tenant).to_json) == part &&
          published.except("appearance") == draft.except("appearance")
      end
    end

    def release_for(site_tenant, at: Time.current, requested: Current.kiosk_release)
      scoped(site_tenant) do
        current = KioskRelease.effective(site_tenant.site, at: at)
        next current if requested.blank? || current.nil? || requested == current.public_id
        # Parcours commencé avant la toute première publication (m2) : lecture directe tant que la première version a
        # moins de PREVIOUS_GRACE.
        if requested == NO_RELEASE
          first = KioskRelease.served(site_tenant.site, at: at).minimum(:publish_at)
          next first > at - KioskRelease::PREVIOUS_GRACE ? nil : current
        end

        # Versions servies depuis moins de PREVIOUS_GRACE, plus celle qui était en vigueur juste avant (la plus ancienne
        # qu'on puisse encore accepter).
        recent = KioskRelease.served(site_tenant.site, at: at).where(publish_at: (at - KioskRelease::PREVIOUS_GRACE)..).to_a
        older = KioskRelease.served(site_tenant.site, at: at - KioskRelease::PREVIOUS_GRACE).where.not(id: recent.map(&:id)).first
        chain = recent + [ older ].compact
        index = chain.index { |release| release.public_id == requested }
        # Acceptée si celle qui l'a remplacée (la suivante, plus récente) est entrée en vigueur il y a moins de la fenêtre.
        index&.positive? && chain[index - 1].publish_at > at - KioskRelease::PREVIOUS_GRACE ? chain[index] : current
      end
    end

    # Part figée de la version de ce visiteur, ou nil (aucune version : lecture directe).
    def part(key, site_tenant, at: Time.current)
      release_for(site_tenant, at: at)&.part(key)
    end

    # Ce que la tablette reçoit des parts publiées, fusionné dans l'entité servie (HomeController#tenant_json).
    def serve(site_tenant, at: Time.current, release: release_for(site_tenant, at: at, requested: nil))
      return {} unless release

      @parts.each_with_object({}) do |(key, part), served|
        frozen = release.part(key)
        served.merge!(part.serve(frozen, site_tenant)) unless frozen.nil?
      end
    end

    # Publie (maintenant si `at` est nil ou passé) ou programme le brouillon courant. Une version déjà programmée est
    # remplacée (annulée) : la nouvelle porte les brouillons les plus récents. Refus si une part n'est pas publiable.
    # Contrôle et instantané pris SOUS le verrou, dans la portée de l'entité (contrôle de code m3 : appel depuis un job
    # ou la console, éditions simultanées).
    def publish!(site_tenant, author:, at: nil, now: Time.current)
      scoped(site_tenant) do
        KioskRelease.transaction do
          site_tenant.lock!
          problems = problems(site_tenant)
          raise Unpublishable, problems if problems.any?

          # Figé SOUS le verrou (recontrôle de 24b0d3e8) : la purge des vidéos (SafetyVideoSweepJob) prend le même verrou ;
          # une vidéo lue ici est donc citée par la version validée avant que la purge ne la regarde.
          snapshot = freeze_snapshot!(site_tenant)
          promote_due!(site_tenant.site, now: now)
          if (pending = KioskRelease.scheduled_for(site_tenant.site))
            cancel_row!(pending, by: author, now: now, reason: "replaced")
          end
          immediate = at.nil? || at <= now
          release = KioskRelease.create!(
            site: site_tenant.site, number: next_number(site_tenant.site), snapshot: snapshot, author: author,
            state: immediate ? "published" : "scheduled", publish_at: immediate ? now : at, published_at: immediate ? now : nil
          )
          keep_files!(release, site_tenant)
          if immediate
            supersede_older!(release)
            audit("kiosk_release.published", release, actor: author, extra: { "origin" => "now" })
          else
            audit("kiosk_release.scheduled", release, actor: author)
          end
          release
        end
      end
    end

    # Retour arrière en un geste (plan du lot 4 §1.5 et §3.1) : republie MAINTENANT une COPIE de l'instantané d'une
    # version déjà servie, sous un nouveau numéro. Rien n'est écrasé (instantanés immuables) ; les brouillons des lots ne
    # changent pas ; une version programmée en attente est annulée (« replaced »), comme pour toute publication.
    def restore!(source, by:, now: Time.current)
      ActsAsTenant.with_tenant(source.tenant) do
        KioskRelease.transaction do
          source.site.site_tenant_for(source.tenant).lock!
          promote_due!(source.site, now: now)
          source.reload
          effective = KioskRelease.effective(source.site, at: now)
          raise NotRestorable unless %w[published superseded].include?(source.state) && source.id != effective&.id
          problems = snapshot_problems(source.snapshot)
          raise Unpublishable, problems if problems.any?

          if (pending = KioskRelease.scheduled_for(source.site))
            cancel_row!(pending, by: by, now: now, reason: "replaced")
          end
          release = KioskRelease.create!(
            site: source.site, number: next_number(source.site), snapshot: source.snapshot, author: by,
            state: "published", publish_at: now, published_at: now
          )
          keep_files!(release, source.site.site_tenant_for(source.tenant), source: source)
          supersede_older!(release)
          audit("kiosk_release.published", release, actor: by, extra: { "origin" => "restore", "restored" => restored(source) })
          release
        end
      end
    end

    # Fichiers servis par la version (logo, fond : DECISIONS Axionyx 03h52) rattachés à elle, pour qu'un changement de la
    # fiche n'atteigne la tablette qu'à « Publier ». Chaque part qui sert des fichiers déclare keep!.
    def keep_files!(release, site_tenant, source: nil)
      @parts.each_value { |part| part.keep!(release, site_tenant, source: source) if part.respond_to?(:keep!) }
    end

    def reschedule!(release, at:, by:, now: Time.current)
      ActsAsTenant.with_tenant(release.tenant) do
        KioskRelease.transaction do
          release.lock!
          raise NotScheduled unless release.scheduled? && release.publish_at > now

          before = release.publish_at
          release.update!(publish_at: [ at, now ].max)
          audit("kiosk_release.rescheduled", release, actor: by, before: before)
          promote_due!(release.site, now: now) if at <= now
          release
        end
      end
    end

    def cancel!(release, by:, now: Time.current)
      ActsAsTenant.with_tenant(release.tenant) do
        KioskRelease.transaction do
          release.lock!
          raise NotScheduled unless release.scheduled? && release.publish_at > now

          cancel_row!(release, by: by, now: now, reason: "cancelled")
          release
        end
      end
    end

    # Échéances (KioskReleaseTickJob, chaque minute, et avant toute publication) : une version programmée dont l'heure
    # est passée devient « publiée » ; les plus anciennes deviennent « remplacées ». Idempotent. La tablette n'attend
    # jamais cette tâche (version effective calculée) : elle ne fait que les états et le journal.
    # Verrou sur la ligne (contrôle de code m4) : la tâche et une publication simultanée ne promeuvent jamais deux fois.
    def promote_due!(site, now: Time.current)
      KioskRelease.where(site: site, state: "scheduled").where(publish_at: ..now).pluck(:id).each do |id|
        release = KioskRelease.lock.find_by(id: id, state: "scheduled")
        next unless release

        release.update!(state: "published", published_at: release.publish_at)
        supersede_older!(release)
        audit("kiosk_release.published", release, actor: "kiosk_release_schedule", extra: { "origin" => "schedule" })
      end
    end

    private

    def scoped(site_tenant, &)
      ActsAsTenant.with_tenant(site_tenant.tenant, &)
    end

    def next_number(site)
      (KioskRelease.where(site: site).maximum(:number) || 0) + 1
    end

    def supersede_older!(release)
      KioskRelease.where(site: release.site, state: "published").where.not(id: release.id)
                  .where(publish_at: ..release.publish_at)
                  .find_each { |older| older.update!(state: "superseded", superseded_at: release.publish_at) }
    end

    def cancel_row!(release, by:, now:, reason:)
      release.update!(state: "cancelled", cancelled_at: now, cancelled_by: by)
      audit("kiosk_release.cancelled", release, actor: by, extra: { "reason" => reason })
    end

    # Champs écrits en toutes lettres ici (le catalogue du Journal les relève dans cette méthode) ; « origin » :
    # ORIGINS, « reason » : CANCEL_REASONS et INITIAL_REASONS (énumérés dans Seuil::AuditCatalog).
    # Version reprise par un retour arrière : le journal dit « Retour à la version X (publiée
    # le …) » ; numéro et date de la version reprise, jamais son identifiant.
    def restored(source) = { "number" => source.number, "published_at" => source.published_at&.utc&.iso8601 }

    def audit(action, release, actor:, extra: {}, before: nil)
      after = { "release" => release.public_id, "number" => release.number, "site" => release.site.public_id,
                "publish_at" => release.publish_at.iso8601, "sha" => release.short_sha,
                "origin" => extra["origin"], "reason" => extra["reason"], "restored" => extra["restored"] }.compact
      Seuil::Audit.record(action, subject: release, actor: actor, after: after,
                                  before: before && { "publish_at" => before.iso8601 })
    end
  end
end
