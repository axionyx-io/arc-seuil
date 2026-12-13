# frozen_string_literal: true

module Seuil
  module Adapters
    module Sms
      # SMS de l'instance de DÉMONSTRATION remis par e-mail (refonte visuelle 27/11, points 9 et 18 ; ordre d'Axionyx du 27/11
      # 21h07 : « Alors tu remplaces le SMS par un mail pour la démo. » ; ADR-0028, addendum). SEUIL_SMS_ADAPTER=demo_email,
      # en mode démonstration seulement : hors de lui, tout envoi est refusé (rien n'est stocké ni envoyé), et en
      # production sans démonstration l'adaptateur est refusé au démarrage comme le factice (simulé, production_guard!).
      # Mêmes contrôles qu'une passerelle (numéro E.164, indicatif permis, longueur) ; la remise elle-même (texte gardé
      # chiffré pour l'aperçu, e-mail de la boîte de démonstration, relais réel par l'API arc-notifications vers une
      # adresse de la liste blanche) est faite par DemoSms, toujours en job, jamais dans une requête.
      class DemoEmail < Base
        NAME = "demo_email"

        # Notification `sms` remise (posée par SmsDeliveryJob) ; sans elle (contrat, contrôle), rien n'est remis.
        attr_accessor :notification

        def initialize(**)
          super()
        end

        def send_sms(to:, body:)
          number = checked!(to, body)
          raise Error, "SMS par e-mail : mode démonstration seulement" unless Seuil::Demo.enabled?

          DemoSms.deliver!(notification, body) if notification
          MessageRef.new(id: "D-#{SecureRandom.hex(4)}", to: number, status: "sent")
        end

        def status(message_ref) = message_ref

        def healthy? = true

        # Aucun SMS ne part : c'est une simulation, jamais un système réel (mode « simulated »).
        def simulated? = true

        def label = NAME
      end
    end
  end
end
