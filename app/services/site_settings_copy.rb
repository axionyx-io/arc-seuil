# frozen_string_literal: true

# Copie des réglages d'un site vers un autre site de la MÊME entité (ADM-15) : groupes choisis par l'administrateur,
# aperçu des changements avant toute écriture, puis copie journalisée. Jamais copiés : le site par défaut et le partage
# du registre (décisions propres à chaque site), la phrase du Wi-Fi (secret), les données du bâtiment (adresse, fuseau,
# plans : propres au site et partagés avec les autres entités). Seule exception du bâtiment : l'heure du départ
# automatique (groupe « departure », plan l.101), copiée seulement par l'entité qui GÈRE le bâtiment du site cible (même
# règle que son édition à la main, SitePolicy#manage_site?) ; sinon la copie est refusée. Logo et fond sont recopiés en nouveaux fichiers : le
# retrait sur un site ne touche jamais l'autre.
class SiteSettingsCopy
  GROUPS = {
    # texts_doc : mise en forme des mêmes textes (V2 point 15), copiée avec eux, montrée et journalisée sous « texts ».
    "texts" => %w[texts texts_doc], "colors" => %w[colors], "hosts" => %w[hosts_mode host_logins], "policies" => %w[policy_kinds],
    "kiosk" => %w[expected_only employee_presence], "badges" => %w[access_control badge_margin_min default_access_profile],
    "labels" => %w[label_width_mm label_height_mm], "wifi" => %w[wifi_enabled], "theme" => [], "departure" => [],
    "notifications" => %w[reminder_enabled reminder_at overstay_alert overstay_margin_min parcel_reminder_hours reception_email]
  }.freeze
  # Réglages jamais copiés, chacun avec sa raison. Tout attribut de SiteSettings est dans un groupe ou ici :
  # spec/services/site_settings_copy_spec.rb échoue sur un réglage nouveau qui n'est dans aucun des deux.
  EXCLUDED = {
    "default_site" => "décision propre à chaque site (un seul site par défaut par entité)",
    "shared_registry" => "partage du registre consenti site par site par chaque entité (REC-01)",
    "shared_watchlist" => "partage de la liste de surveillance, accord propre à chaque site et à chaque entité (SEC-04)"
  }.freeze

  class Invalid < StandardError; end
  # Groupe du bâtiment demandé vers un site dont l'entité ne gère pas le bâtiment : refus nommé (dit à l'écran).
  class BuildingNotManaged < Invalid; end

  # Champs du bâtiment (Site) que copie un groupe, hors SiteSettings.
  BUILDING = { "departure" => %w[auto_checkout_at] }.freeze

  def initialize(source:, target:, groups:, manage_building: false)
    raise Invalid, "même site" if source.id == target.id
    raise Invalid, "autre entité" unless source.tenant_id == target.tenant_id

    @source = source
    @target = target
    @groups = Array(groups).map(&:to_s) & GROUPS.keys
    raise Invalid, "aucun groupe" if @groups.empty?
    raise BuildingNotManaged, "bâtiment géré par une autre entité" if (@groups & BUILDING.keys).any? && !manage_building
  end

  # { clé => { "from" => valeur cible actuelle, "to" => valeur copiée } } ; logo et fond par leur seule présence.
  def changes
    from = @target.site_settings.to_h
    to = @source.site_settings.to_h
    keys = @groups.flat_map { |group| GROUPS.fetch(group) }
    settings = keys.filter_map { |key| [ key, { "from" => from[key], "to" => to[key] } ] unless from[key] == to[key] }.to_h
    # Mise en forme seule différente : c'est un changement des textes (même champ à l'écran et au journal).
    settings["texts"] ||= { "from" => from["texts"], "to" => to["texts"] } if settings.delete("texts_doc")
    settings.merge(asset_changes).merge(building_changes)
  end

  def apply!
    changed = changes
    SiteTenant.transaction do
      building = BUILDING.values.flatten
      settings = changed.except(*SiteTenant::THEME_ASSETS.keys, *building).transform_values { |value| value["to"] }
      settings["texts_doc"] = @source.site_settings.to_h["texts_doc"] if settings.key?("texts") # textes et leur mise en forme ensemble
      @target.update_settings!(settings) if settings.any?
      (changed.keys & SiteTenant::THEME_ASSETS.keys).each { |kind| copy_asset!(kind) }
      if (fields = changed.keys & building).any?
        @target.site.update!(fields.index_with { |field| @source.site.public_send(field) })
        Seuil::Audit.record("site.updated", subject: @target.site, after: { "fields" => fields, "copied_from" => @source.site.public_id })
      end
      Seuil::Audit.record("site_tenant.updated", subject: @target.site,
                                                 after: { "fields" => changed.keys, "copied_from" => @source.site.public_id })
    end
    changed
  end

  private

  # Heure du départ automatique en « HH:MM » (fuseau du site), comparée telle qu'affichée.
  def building_changes
    (@groups & BUILDING.keys).flat_map { |group| BUILDING.fetch(group) }.filter_map do |field|
      from = @target.site.public_send(field)&.strftime("%H:%M")
      to = @source.site.public_send(field)&.strftime("%H:%M")
      [ field, { "from" => from, "to" => to } ] unless from == to
    end.to_h
  end

  def asset_changes
    return {} unless @groups.include?("theme")

    SiteTenant::THEME_ASSETS.keys.filter_map do |kind|
      source = @source.public_send(kind)
      target = @target.public_send(kind)
      next if source.attached? == target.attached? && (!source.attached? || source.blob.checksum == target.blob.checksum)

      [ kind, { "from" => target.attached?, "to" => source.attached? } ]
    end.to_h
  end

  def copy_asset!(kind)
    source = @source.public_send(kind)
    target = @target.public_send(kind)
    return target.purge unless source.attached?

    target.attach(io: StringIO.new(source.download), filename: source.filename.to_s, content_type: source.content_type)
  end
end
