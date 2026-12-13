# frozen_string_literal: true

module Seuil
  module Adapters
    # Identité d'un adaptateur, pour l'affichage et le journal : un adaptateur factice (« Fake ») est une simulation ;
    # un connecteur réel peut aussi viser le simulateur fourni (recette sans système réel), il le déclare alors.
    module Describable
      def simulated?
        self.class.name.demodulize == "Fake"
      end

      # Le dialogue avec le système réel repose-t-il sur un contrat vérifié (documentation du fournisseur) ? Un
      # connecteur écrit sur un contrat supposé ne doit jamais passer pour réel (G5 PC2).
      def verified?
        true
      end

      # Aucun système relié : l'adaptateur fonctionne sans équipement (la phrase du jour du Wi-Fi invité, saisie par
      # l'administrateur, sans contrôleur). Ni simulation, ni système réel : dit tel quel à l'écran (revue du 12/11, T18).
      def manual?
        false
      end

      # Aucun système relié (adaptateur « none » : défaut de production de Teams et du SMS) : rien n'est envoyé.
      def unlinked?
        false
      end

      # « none », « simulated », « manual », « unverified » ou « real » : seul « real » est affiché comme un système réel
      # relié.
      def mode
        return "none" if unlinked?
        return "simulated" if simulated?
        return "manual" if manual?

        verified? ? "real" : "unverified"
      end

      # « fake », « exos », « exos-simulator », « exos-unverified »… : enregistré avec les objets émis (badges) et
      # montré à l'écran.
      def label
        base = self.class.name.demodulize.underscore
        case mode
        when "simulated" then base == "fake" ? base : "#{base}-simulator"
        when "unverified" then "#{base}-unverified"
        else base
        end
      end
    end
  end
end
