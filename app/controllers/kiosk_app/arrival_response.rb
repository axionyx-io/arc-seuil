# frozen_string_literal: true

module KioskApp
  # Réponse commune d'une arrivée enregistrée (KIO-06, KIO-09) et prévenance de l'hôte (NOT-01) : identifiant
  # public du passage, nom de l'hôte, textes du site dans la langue du visiteur, QR de sortie (substitut du badge
  # au lot 1, KIO-07) ; jamais les données saisies.
  module ArrivalResponse
    private

    def notify_host(check_in)
      ArrivalRecorder.after_arrival!(check_in)
    end

    # greeting : seulement pour un visiteur IDENTIFIÉ (QR, e-mail, déjà venu·e) ; un visiteur sans rendez-vous ne reçoit
    # jamais en écho ce qu'il a tapé (KIO-09) : sa tablette compose la salutation avec sa propre saisie.
    def arrival_json(check_in, greeting: true)
      # Textes publiés de la version de ce visiteur (part « texts »).
      st = chosen_site_tenant
      values = arrival_text_values(check_in, identified: greeting)
      badge = BadgeLifecycle.expected?(check_in)
      { check_in: { public_id: check_in.public_id }, host: { name: check_in.visit.host_user.name, notified: check_in.visit.host_user.email.present? },
        waiting_area: check_in.waiting_area, instructions: TextsPart.site_text(st, :instructions, values: values),
        badge_instructions: (TextsPart.site_text(st, :badge_instructions, values: values) if badge),
        # Contenu riche (V2 point 15) : mêmes textes en HTML de notre rendu serveur assaini, seule source du v-html ;
        # texte brut gardé pour les tablettes pas encore rechargées. Au revoir avec le prénom d'un visiteur identifié.
        waiting_area_html: check_in.waiting_area_html, instructions_html: TextsPart.site_text_html(st, :instructions, values: values),
        badge_instructions_html: (TextsPart.site_text_html(st, :badge_instructions, values: values) if badge),
        farewell: TextsPart.site_text(st, :farewell, values: values), farewell_html: TextsPart.site_text_html(st, :farewell, values: values),
        departure_qr: QrImage.data_uri(QrToken.departure(check_in)), preview: Current.preview?,
        label_url: browser_label_url(check_in), wifi: wifi_json(check_in) }
        .merge(greeting ? { greeting: VisitorGreeting.for_check_in(check_in, chosen_tenant.locales) } : {}) # V2-4 : salutation
    end

    # Données d'un texte du site au récapitulatif (contextes site_text.*) : l'hôte (déjà rendu ci-dessus) ; le nom du
    # visiteur seulement s'il est IDENTIFIÉ (même règle que la salutation) : jamais l'écho de ce qu'un visiteur sans
    # rendez-vous a tapé (KIO-09), sa donnée reste alors vide.
    def arrival_text_values(check_in, identified:)
      values = { "host.name" => check_in.visit.host_user.name }
      return values unless identified

      values.merge("visitor.first_name" => check_in.visitor.first_name, "visitor.name" => check_in.visitor.full_name)
    end

    # Wi-Fi invité (NOT-03, KIO-06) : « email » (ligne « accès Wi-Fi envoyé par e-mail ») ou « screen » (le
    # récapitulatif interroge /kiosk/wifi avec ce jeton) ; rien pour une simulation ni en aperçu.
    # L'arrivée est déjà enregistrée : un adaptateur Wi-Fi mal configuré (clé UniFi manquante…) ou en erreur ne doit
    # jamais changer cette réponse en 500, sinon le visiteur, devant une erreur, s'annoncerait une seconde fois
    # (résilience). L'annonce est alors omise ; l'identifiant reste remis par WifiCredentialJob ou la réception.
    def wifi_json(check_in)
      mode = begin
        Current.preview? ? nil : GuestWifi.announcement(check_in)
      rescue StandardError => e
        Rails.logger.error({ event: "wifi.announcement_failed", check_in: check_in.public_id, error: e.class.name }.to_json)
        nil
      end
      return nil if mode.nil?

      { mode: mode, url: mode == "screen" ? kiosk_wifi_path(tenant: check_in.tenant.public_id, token: QrToken.departure(check_in)) : nil }
    end

    # Étiquette à imprimer depuis l'iPad (REC-07) : type qui le prévoit et impression par le navigateur (Q3) ; avec
    # une imprimante de serveur, ArrivalRecorder l'a déjà mise en file (LabelPrintJob).
    def browser_label_url(check_in)
      return nil if Current.preview? || !check_in.visit.visitor_type.print_label
      return nil unless Seuil::Adapters.name_for(:printing, tenant: check_in.tenant) == "browser"

      kiosk_label_path(tenant: check_in.tenant.public_id, token: QrToken.departure(check_in))
    end
  end
end
