# frozen_string_literal: true

module Seuil
  module Adapters
    module AccessControl
      # Aucun contrôle d'accès relié (« none ») : défaut en production quand SEUIL_ACCESS_CONTROL_ADAPTER n'est pas
      # réglé. Aucun badge n'est émis ni présenté comme émis : BadgeLifecycle n'en propose pas à l'arrivée et refuse une
      # demande manuelle (« contrôle d'accès non relié ») ; un badge émis par un système réel se retire toujours par
      # l'adaptateur qui l'a émis (Badge#adapter). Affiché « non relié ».
      class None < Base
        def initialize(**)
          super()
        end

        def create_person(first_name:, last_name:, company: nil)
          raise Error, "contrôle d'accès non relié"
        end

        def issue_badge(person_ref, access_profile:, valid_until:)
          raise Error, "contrôle d'accès non relié"
        end

        def revoke_badge(badge_ref)
          raise Error, "contrôle d'accès non relié"
        end

        def status(badge_ref)
          raise Error, "contrôle d'accès non relié"
        end

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
