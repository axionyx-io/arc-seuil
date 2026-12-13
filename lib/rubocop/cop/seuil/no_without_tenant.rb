# frozen_string_literal: true

module RuboCop
  module Cop
    module Seuil
      # Interdit `ActsAsTenant.without_tenant` et `ActsAsTenant.with_tenant(nil)` hors des
      # modules explicitement autorisés (accès inter-entités voulus : CrossTenant::*, KioskApp::SiteScope,
      # tâches de maintenance). Chaque emplacement autorisé est listé ici, relu par un humain,
      # et couvert par spec/isolation (SECU-04, ADR-0003).
      #
      # @example
      #   # bad
      #   ActsAsTenant.without_tenant { Visit.count }
      #
      #   # good (dans app/models/cross_tenant/site_registry.rb uniquement)
      #   CrossTenant::SiteRegistry.for(site, actor)
      class NoWithoutTenant < Base
        MSG = "ActsAsTenant.without_tenant est réservé aux modules CrossTenant::* et KioskApp::SiteScope " \
              "(SECU-04). Passez par eux, ou ajoutez le fichier à la liste blanche avec relecture humaine."

        ALLOWED_PATHS = %w[
          app/models/cross_tenant/
          app/controllers/kiosk_app/site_scope.rb
          app/jobs/maintenance/
          db/seeds
          lib/tasks/
          spec/
        ].freeze

        RESTRICT_ON_SEND = %i[without_tenant].freeze

        def_node_matcher :without_tenant_call?, <<~PATTERN
          (send (const {nil? cbase} :ActsAsTenant) :without_tenant ...)
        PATTERN

        def on_send(node)
          return unless without_tenant_call?(node)
          return if allowed_path?(processed_source.file_path)

          add_offense(node)
        end

        private

        def allowed_path?(path)
          relative = path.to_s.sub("#{Dir.pwd}/", "")
          ALLOWED_PATHS.any? { |prefix| relative.start_with?(prefix) }
        end
      end
    end
  end
end
