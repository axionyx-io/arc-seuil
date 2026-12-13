# frozen_string_literal: true

module App
  module Admin
    # Sites de l'entité (ADM-02, ADM-03) : liste, création (rattachée à l'entité courante, qui en devient
    # l'entité principale), réglages propres à l'entité (site_tenants.settings : site par défaut, hôtes
    # disponibles, lieu d'attente, consignes) et champs du bâtiment (nom, adresse, fuseau, départ
    # automatique, plans d'accès et de parking). Un site partagé n'expose jamais les autres entités (SECU-04).
    class SitesController < BaseController
      include PublishedTextsFreeze
      include ThemeAssetSending
      include RichTextParams
      # Réglages du site figés par la part « texts » (lot 3) : leur premier enregistrement gèle d'abord ce qui est servi.
      TEXT_SETTINGS = %w[texts texts_doc policy_kinds].freeze
      PLAN_TYPES = %w[application/pdf image/png image/jpeg].freeze
      PLAN_MAX_BYTES = 5.megabytes

      after_action :verify_policy_scoped, only: :index
      # Pas d'enveloppe automatique du JSON dans `site` : une entité non principale d'un site partagé n'envoie que
      # ses réglages, et une enveloppe vide passait pour une modification du bâtiment (400, défaut du lot 1 vu au
      # lot 2 en activant le registre partagé).
      wrap_parameters false

      def index
        authorize Site
        sites = policy_scope(Site).includes(:site_tenants).order(:name)
        render json: { sites: sites.map { |site| site_json(site) } }
      end

      def show
        site = find_site
        authorize site
        render json: { site: site_json(site, detail: true) }
      end

      def create
        authorize Site
        # Quota de sites de l'abonnement (point d'extension :billing, édition Cloud) ; jamais atteint en Community.
        if Seuil::Extensions.for(:billing).quota_reached?(current_tenant, :sites)
          return render json: { error: "quota", details: [ t("app.sites_quota") ] }, status: :payment_required
        end

        site = Site.new(site_params)
        Site.transaction do
          site.save!
          attach_plans!(site)
          site_tenant = site.site_tenants.create!(tenant: current_tenant, primary: true, settings: SiteSettings.new.to_h)
          apply_settings!(site_tenant) if params.key?(:settings)
        end
        Seuil::Audit.record("site.created", subject: site, after: { "name" => site.name })
        render json: { site: site_json(site.reload, detail: true) }, status: :created
      end

      def update
        site = find_site
        authorize site
        site_tenant = site.site_tenant_for(current_tenant)
        Site.transaction do
          update_building!(site) if building_change?
          apply_settings!(site_tenant) if params.key?(:settings)
          apply_wifi!(site_tenant) if params.key?(:wifi)
          attach_theme_assets!(site_tenant)
        end
        render json: { site: site_json(site.reload, detail: true) }
      end

      def destroy
        site = find_site
        authorize site
        if site.kiosks.exists? || Visit.exists?(site_id: site.id)
          return render json: { error: "invalid", details: [ t("app.admin.sites.in_use") ] }, status: :unprocessable_content
        end

        # Journalisé avant la suppression : le sujet doit encore exister pour être rattaché à l'événement.
        Site.transaction do
          Seuil::Audit.record("site.deleted", subject: site, before: { "name" => site.name })
          site.destroy!
        end
        head :no_content
      end

      # Copie des réglages de l'entité de ce site vers un autre de ses sites (ADM-15) : aperçu (`apply` absent), puis copie.
      def copy_settings
        source = find_site
        authorize source, :update?
        target = policy_scope(Site).find_by_public_id!(params.expect(:target))
        authorize target, :update?
        copy = SiteSettingsCopy.new(source: source.site_tenant_for(current_tenant), target: target.site_tenant_for(current_tenant),
                                    groups: Array(params[:groups]), manage_building: policy(target).manage_site?)
        applied = ActiveModel::Type::Boolean.new.cast(params[:apply]) == true
        render json: { changes: applied ? copy.apply! : copy.changes, applied: applied }
      rescue SiteSettingsCopy::BuildingNotManaged
        render json: { error: "building_not_managed", details: [ t("app.admin.copy_building_not_managed") ] }, status: :unprocessable_content
      rescue SiteSettingsCopy::Invalid
        render json: { error: "invalid", details: [ t("app.forms.invalid") ] }, status: :unprocessable_content
      end

      # Plan d'accès ou de parking (fichier chiffré au repos), servi en pièce jointe.
      def plan
        site = find_site
        authorize site
        kind = Site::PLANS.find { |p| p == params[:kind].to_s }
        attachment = kind && site.public_send(kind)
        raise ActiveRecord::RecordNotFound unless attachment&.attached?

        send_data attachment.download, filename: attachment.filename.to_s, type: attachment.content_type, disposition: "attachment"
      end

      # Logo ou fond du thème de l'entité sur ce site (aperçu dans le back-office).
      def theme_asset
        site = find_site
        authorize site, :show?
        send_theme_asset(site.site_tenant_for(current_tenant), params[:kind].to_s)
      end

      # Phrase Wi-Fi du jour générée par Seuil (G5 PC2) : en attente, montrée une seule fois ; elle ne devient active
      # (remise aux visiteurs) qu'à l'activation, une fois posée sur le réseau invité. Écriture et audit dans la même
      # transaction : rien n'est actif sans être tracé.
      def wifi_passphrase
        site = find_site
        authorize site, :update?
        site_tenant = site.site_tenant_for(current_tenant)
        phrase = SiteTenant.transaction do
          Seuil::Audit.record("site_tenant.updated", subject: site, after: { "fields" => [ "wifi_passphrase_pending" ], "generated" => true })
          site_tenant.generate_wifi_passphrase!
        end
        response.headers["Cache-Control"] = "no-store"
        render json: { passphrase: phrase }
      end

      def activate_wifi_passphrase
        site = find_site
        authorize site, :update?
        site_tenant = site.site_tenant_for(current_tenant)
        SiteTenant.transaction do
          site_tenant.activate_wifi_passphrase!
          Seuil::Audit.record("site_tenant.updated", subject: site, after: { "fields" => [ "wifi_passphrase" ], "generated" => true })
        end
        render json: { wifi: { passphrase_set: true, passphrase_today: true } }
      end

      private

      def find_site
        policy_scope(Site).includes(:site_tenants).find_by_public_id!(params[:id])
      end

      # params.expect : une valeur scalaire à la place d'un objet (?site=x) donne 400, jamais 500.
      # Entrées du bâtiment (ADM-16) : les adresses en copie de l'avis d'arrivée sont celles de l'entité qui gère le
      # bâtiment ; une autre entité du site partagé voit les entrées, jamais ces adresses (isolation, revue sécurité 273be21).
      def entrances_json(site)
        # Éditeur riche (V2 point 15) : lieu d'attente de chaque entrée en document par langue (texte d'avant converti).
        list = site.entrance_list.map do |entrance|
          entrance.merge("waiting_area_doc_i18n" => Site.waiting_area_documents(entrance).transform_values(&:to_h))
        end
        site.managed_by?(current_tenant) ? list : list.map { |e| e.except("notify_emails") }
      end

      def site_params
        @site_params ||= params.expect(site: [ :name, :address, :time_zone, :auto_checkout_at,
                                               { assembly_points: [ [ :key, { name_i18n: Tenant::SUPPORTED_LOCALES } ] ] },
                                               { entrances: [ [ :key, { name_i18n: Tenant::SUPPORTED_LOCALES, waiting_area_i18n: Tenant::SUPPORTED_LOCALES, notify_emails: [] } ] ] } ])
                               .tap { |permitted| rich_waiting_areas!(permitted) }
      end

      # Lieu d'attente d'une entrée en contenu riche (V2 point 15) : `waiting_area_doc_i18n` ({ langue => SeuilDoc }) d'une
      # entrée remplace son `waiting_area_i18n`, tiré du document ; sans document, l'entrée garde le texte envoyé.
      # Document refusé : 422 (RichTextParams), rien d'écrit.
      def rich_waiting_areas!(permitted)
        submitted = params.dig(:site, :entrances)
        return unless permitted.key?(:entrances) && submitted.is_a?(Array)

        permitted[:entrances] = permitted[:entrances].each_with_index.map do |entrance, index|
          raw = submitted[index].respond_to?(:key?) ? submitted[index][:waiting_area_doc_i18n] : nil
          next entrance if raw.nil?

          # Même garde que texts_doc_param (G5 de l'assemblage, LOW) : une chaîne ou une liste donne 422, jamais une 500.
          hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
          raise RichText::Document::Invalid, [ "rich_text.not_a_document" ] unless hash.is_a?(Hash)
          raise RichText::Document::Invalid, [ "rich_text.too_large" ] if hash.to_json.bytesize > RichText::Schema.limits.fetch("json_bytes") * Tenant::SUPPORTED_LOCALES.size

          docs, texts = begin
            RichText::Translations.assign(JSON.parse(hash.to_json), **SiteSettings.rich(:waiting_area),
                                          values: { "tenant.name" => current_tenant.name, "site.name" => params.dig(:site, :name).presence || Site.find_by(public_id: params[:id])&.name })
          rescue RichText::Document::Invalid => e
            raise e.with(field: "entrance_waiting_#{index}") # même nom que le champ de l'écran (SiteEdit)
          end
          entrance.merge(waiting_area_i18n: texts, waiting_area_doc_i18n: docs.presence).compact
        end
      end

      # Réglages envoyés, textes du site en contenu riche compris (V2 point 15) : `settings.texts_doc`
      # ({ clé => { langue => SeuilDoc } }, clés envoyées seulement) remplace `settings.texts` de ces clés ; le texte brut
      # en est tiré (SiteSettings#rich_text_changes). Document refusé : 422 (RichTextParams), rien d'écrit.
      def settings_changes(site_tenant)
        changes = settings_params.to_h
        raw = texts_doc_param
        return changes unless raw

        known = { "tenant.name" => current_tenant.name, "site.name" => site_tenant.site.name }
        changes.merge(site_tenant.site_settings.merge(changes).rich_text_changes(raw, values: known))
      end

      def texts_doc_sent? = params[:settings].respond_to?(:key?) && !params[:settings][:texts_doc].nil?

      def texts_doc_param
        return nil unless texts_doc_sent?

        raw = params[:settings][:texts_doc]

        hash = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw
        raise RichText::Document::Invalid, [ "rich_text.not_a_document" ] unless hash.is_a?(Hash)
        raise RichText::Document::Invalid, [ "rich_text.too_large" ] if hash.to_json.bytesize > RichText::Schema.limits.fetch("json_bytes") * Tenant::SUPPORTED_LOCALES.size

        JSON.parse(hash.to_json).slice(*SiteSettings::TEXT_KEYS)
      end

      def settings_params
        @settings_params ||= settings_params!
      rescue ActionController::ParameterMissing
        # Seuls les textes en contenu riche sont envoyés (texts_doc_param les lit à part) : aucun autre réglage.
        raise unless texts_doc_sent?

        @settings_params = ActionController::Parameters.new.permit!
      end

      def settings_params!
        params.expect(settings: [ :default_site, :hosts_mode, :shared_registry, :shared_watchlist, :access_control, :badge_margin_min, :default_access_profile,
                                  :label_width_mm, :label_height_mm, :wifi_enabled, :expected_only, :reminder_enabled, :reminder_at, :overstay_alert, :overstay_margin_min, :parcel_reminder_hours, :reception_email, :employee_presence,
                                  { host_logins: [], colors: SiteSettings::COLOR_KEYS, policy_kinds: [],
                                    texts: SiteSettings::TEXT_KEYS.index_with { Tenant::SUPPORTED_LOCALES } } ])
      end

      def building_change?
        params.key?(:site) || Site::PLANS.any? { |p| params[p].present? || params["remove_#{p}"].present? }
      end

      def update_building!(site)
        authorize site, :manage_site?
        # Lieux d'attente des entrées (part « texts ») : gel paresseux de CHAQUE entité du site avant l'enregistrement (les
        # entrées sont communes au bâtiment : sans cela, la tablette d'une autre entité du site verrait un brouillon).
        if params.key?(:site) && site_params.key?(:entrances)
          # Décision Axionyx 07/12 20h00 : site partagé → l'autre entité comprise, motif « shared_site » dans le journal de chacune.
          site_tenants = site.site_tenants.includes(:site, :tenant).to_a
          freeze_served_texts!(site_tenants, reason: ("shared_site" if site_tenants.size > 1))
        end
        site.update!(site_params) if params.key?(:site)
        attach_plans!(site)
        changed = site.saved_changes.keys - %w[updated_at]
        changed += Site::PLANS.select { |p| params[p].present? || params["remove_#{p}"].present? }
        Seuil::Audit.record("site.updated", subject: site, after: { "fields" => changed }) if changed.any?
      end

      # Plans déposés : type contrôlé par les octets de tête, 5 Mo au plus (plan du lot 1 §4.5).
      def attach_plans!(site)
        Site::PLANS.each do |kind|
          site.public_send(kind).purge_later if params["remove_#{kind}"].present?
          next if (file = params[kind]).blank?

          check = UploadCheck.call(file, allowed: PLAN_TYPES, max_bytes: PLAN_MAX_BYTES)
          unless check.ok?
            site.errors.add(kind.to_sym, t("app.admin.uploads.#{check.error}", max: PLAN_MAX_BYTES / 1.megabyte))
            raise ActiveRecord::RecordInvalid, site
          end
          site.public_send(kind).attach(io: file, filename: file.original_filename.to_s.first(120), content_type: check.content_type)
        end
      end

      def apply_settings!(site_tenant)
        # Verrou sur les rattachements de l'entité : deux enregistrements simultanés ne peuvent pas laisser
        # deux sites par défaut (lu et réécrit dans la même transaction).
        SiteTenant.where(tenant_id: current_tenant.id).order(:id).lock.load
        site_tenant.reload
        before = site_tenant.site_settings.to_h
        # Changer le partage de la liste exige aussi watchlist.manage (SEC-04, décision d'Axionyx du 16/11 19h21) ; la même
        # valeur renvoyée par le formulaire n'est pas un changement (idée de cd9aac1 : contrôle propre au champ sensible).
        if settings_params.key?(:shared_watchlist) &&
           ActiveModel::Type::Boolean.new.cast(settings_params[:shared_watchlist]) != before["shared_watchlist"]
          authorize site_tenant.site, :share_watchlist?
        end
        # Textes du site et types de règlement présentés (part « texts ») : gel paresseux avant l'enregistrement.
        # Même fusion que update_settings! (réglages complets, normalisés), comparée sur les seules clés de la part.
        changes = settings_changes(site_tenant)
        merged = site_tenant.site_settings.merge(changes)
        freeze_served_texts!([ site_tenant ]) if merged.valid? && merged.to_h.slice(*TEXT_SETTINGS) != before.slice(*TEXT_SETTINGS)
        site_tenant.update_settings!(changes)
        after = site_tenant.site_settings.to_h
        clear_other_defaults!(site_tenant) if after["default_site"]
        # Mise en forme seule changée (texts_doc) : journalisée comme les textes du site (même champ affiché).
        changed = after.keys.reject { |k| before[k] == after[k] }.map { |k| k == "texts_doc" ? "texts" : k }.uniq
        Seuil::Audit.record("site_tenant.updated", subject: site_tenant.site, after: { "fields" => changed }) if changed.any?
        # Partage du registre modifié : les abonnés temps réel du site revérifient leurs droits (G5 PC1), une fois la
        # modification validée (sinon ils reliraient l'ancien réglage).
        ActiveRecord.after_all_transactions_commit { PresenceChannel.reauthorize_site!(site_tenant.site) } if changed.include?("shared_registry")
      end

      # Wi-Fi invité sans contrôleur (Q2) : SSID et phrase d'accès du site pour l'entité ; la phrase n'est jamais
      # renvoyée ni journalisée (seulement le fait qu'elle a changé).
      def apply_wifi!(site_tenant)
        wifi = params.expect(wifi: %i[ssid passphrase])
        site_tenant.wifi_ssid = wifi[:ssid].to_s.strip.first(64).presence
        site_tenant.wifi_passphrase_pending = nil if wifi[:passphrase].present? # une saisie remplace une phrase en attente
        site_tenant.assign_wifi_passphrase(wifi[:passphrase]) if wifi[:passphrase].present?
        changed = (site_tenant.changed & %w[wifi_ssid wifi_passphrase])
        site_tenant.save!
        Seuil::Audit.record("site_tenant.updated", subject: site_tenant.site, after: { "fields" => changed })
      end

      # Un seul site par défaut par entité (présélectionné à la création d'une visite, VIS-01).
      def clear_other_defaults!(site_tenant)
        SiteTenant.where(tenant_id: current_tenant.id).where.not(id: site_tenant.id).find_each do |other|
          other.update_settings!(default_site: false) if other.site_settings.default_site
        end
      end

      def site_json(site, detail: false)
        site_tenant = site.site_tenant_for(current_tenant)
        settings = site_tenant.site_settings
        json = { public_id: site.public_id, name: site.name, address: site.address, time_zone: site.time_zone,
                 assembly_points: site.assembly_point_list, entrances: entrances_json(site), # ADM-16
                 auto_checkout_at: site.auto_checkout_at&.strftime("%H:%M"), shared: site.shared?,
                 managed: site.managed_by?(current_tenant), default_site: settings.default_site }
        return json unless detail

        # Éditeur riche (V2 point 15) : settings.texts_doc porte un document par texte et par langue, un texte d'avant
        # converti à la lecture (jamais réécrit).
        rich_texts = SiteSettings::TEXT_KEYS.to_h { |key| [ key, settings.text_documents(key).transform_values(&:to_h) ] }.compact_blank
        json.merge(settings: settings.to_h.merge("texts_doc" => rich_texts), hosts: listed_hosts(settings), kiosks_count: site.kiosks.count,
                   wifi: { ssid: site_tenant.wifi_ssid, passphrase_set: site_tenant.wifi_passphrase.present?,
                           passphrase_updated_at: site_tenant.wifi_passphrase_updated_at,
                           passphrase_today: Seuil::Adapters::Wifi::DailyPassphrase.new(site_tenant: site_tenant).current? },
                   plans: Site::PLANS.index_with { |p| attachment_json(site.public_send(p)) },
                   theme: site_tenant.theme.merge(assets: site_tenant.theme[:assets].to_h do |kind, version|
                     [ kind, theme_asset_app_admin_site_path(site, kind: kind, v: version) ]
                   end))
      end

      def attachment_json(attachment)
        return nil unless attachment.attached?

        { filename: attachment.filename.to_s, content_type: attachment.content_type, byte_size: attachment.byte_size }
      end

      # Hôtes nommés par la règle « liste » : nom lu dans l'annuaire, login seul si la personne n'y est plus.
      def listed_hosts(settings)
        return [] unless settings.hosts_mode == "list"

        directory = TenantDirectory.new(current_tenant)
        settings.to_h["host_logins"].map do |login|
          host = directory.find(login)
          { login: login, name: host&.name, department: host&.department, known: host.present? }
        end
      rescue Seuil::Adapters::Directory::Base::Unavailable
        settings.to_h["host_logins"].map { |login| { login: login, name: nil, department: nil, known: false } }
      end
    end
  end
end
