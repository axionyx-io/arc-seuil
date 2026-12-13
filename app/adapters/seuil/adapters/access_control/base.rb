# frozen_string_literal: true

module Seuil
  module Adapters
    module AccessControl
      # Contrôle d'accès (INT-02, REC-05/06) : création de la personne visiteur, badge temporaire avec
      # profil d'accès à l'arrivée, retrait au départ. Premier connecteur réel : dormakaba Exos (lot 2),
      # quand l'interface disponible sera connue (Q1). Les appels se font en job (file de reprise).
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end

        # Crée (ou retrouve) la personne dans le système de contrôle d'accès ; retourne une Person.
        def create_person(first_name:, last_name:, company: nil)
          raise NotImplementedError
        end

        # Émet un badge pour la personne avec le profil d'accès du type de visiteur ; retourne un BadgeRef.
        def issue_badge(person_ref, access_profile:, valid_until:)
          raise NotImplementedError
        end

        # Désactive le badge (départ ou heure de fin, REC-06) ; retourne le BadgeRef mis à jour.
        def revoke_badge(badge_ref)
          raise NotImplementedError
        end

        # État courant du badge.
        def status(badge_ref)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
