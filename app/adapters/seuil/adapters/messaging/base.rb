# frozen_string_literal: true

module Seuil
  module Adapters
    module Messaging
      # Messagerie sortante (INT-03) : invitations, confirmations, notifications d'hôte, documents.
      # L'adaptateur reçoit un Mail::Message prêt (Action Mailer) et le remet au transport ; il rend
      # un MessageRef pour le suivi des rejets.
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end
        # Identifiants refusés par le service (SMTP 535) : une erreur de configuration, pas une panne. Relancée, mais
        # espacée (le relais verrouillerait le compte), et signalée à l'exploitant dès le premier refus (G5 c6c432a, LOW).
        class Misconfigured < Unavailable; end
        # Refus définitif et synchrone du serveur (SMTP 5xx, Graph 4xx hors 429) : pas de relance (INT-03, Q-L2-12).
        class Rejected < Error; end

        # Remet le message au transport ; retourne un MessageRef.
        def deliver(mail)
          raise NotImplementedError
        end

        # Statut connu du message (sent, bounced, unknown).
        def status(message_ref)
          raise NotImplementedError
        end

        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
