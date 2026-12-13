# frozen_string_literal: true

module Journey
  # Types proposés par la tablette (et acceptés à l'arrivée sans rendez-vous), V2-14, décisions Axionyx 03/12 01h08 a et
  # 06h36 : ceux que cite la part « journeys » de la version publiée, avec le nom et l'ordre qu'elle fige. Sans part
  # publiée, ou dans un aperçu (ADM-08, Studio : on y joue aussi ce qui n'est pas publié), les types actifs, en direct.
  module Listing
    Item = Data.define(:type, :name_i18n, :position)

    module_function

    def items(site_tenant)
      entries = entries(site_tenant)
      return VisitorType.active.ordered.includes(:form_fields).map { |type| live(type) } unless entries

      VisitorType.where(public_id: entries.keys).includes(:form_fields).map { |type| frozen(type, entries[type.public_id]) }
                 .sort_by { |item| [ item.position, item.type.key ] }
    end

    # Type choisi à la tablette ou au poste d'accueil : 404 s'il n'est pas proposé.
    def find!(public_id, site_tenant)
      entries = entries(site_tenant)
      return VisitorType.active.find_by_public_id!(public_id) unless entries
      raise ActiveRecord::RecordNotFound unless entries.key?(public_id.to_s)

      VisitorType.find_by_public_id!(public_id)
    end

    # Le type est-il proposé ? Même réponse que items(site_tenant).any? { |i| i.type.id == type.id }, sans charger la
    # liste (profil perf du 08/12 : KioskConfiguration#unlisted_type relisait tous les types et leurs champs à chaque
    # arrivée annoncée, 1,6 ms).
    def listed?(type, site_tenant)
      entries = entries(site_tenant)
      entries ? entries.key?(type.public_id) : type.retired_at.nil?
    end

    def entries(site_tenant)
      return nil if Current.preview? || site_tenant.nil? || !Published.release_part?

      types = KioskPublication.part(:journeys, site_tenant)&.dig("types")
      types if types.is_a?(Hash)
    end

    def live(type) = Item.new(type: type, name_i18n: type.name_i18n, position: type.position)

    # Part figée avant cette règle (sans nom ni ordre) : ceux du type.
    def frozen(type, entry)
      Item.new(type: type, name_i18n: entry["name_i18n"] || type.name_i18n, position: entry["position"] || type.position)
    end
  end
end
