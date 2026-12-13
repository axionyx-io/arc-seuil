# frozen_string_literal: true

module Journey
  # Faits du contexte calculés par le SERVEUR (Journey::Steps::FACTS) ; la tablette les reçoit de lui (réponses
  # d'identification) et n'en décide aucun pour l'arrivée.
  module Facts
    module_function

    # Documents DUS (Q3, KIO-05 ; décision Axionyx 02/12 21h40) : pour un visiteur RECONNU avec certitude (jeton, ou
    # nom + e-mail), tout document à signer en attente — jamais signé (document ajouté), signé puis changé, ou signature
    # expirée. Rend leurs genres (Policy#kind). Visiteur inconnu : aucun, son chemin dessiné décide.
    # La restriction aux documents du TYPE se fait dans Journey::Replay.
    # Depuis le TÉLÉPHONE (KIO-14, `remote`) : jamais reconnu par ce qu'il TAPE, donc aucun document « dû » ni « déjà
    # venu » ; il suit le chemin d'un nouveau visiteur (garde du 27/11, MEDIUM 2 ; décision Axionyx 02/12 22h00, point 1).
    # Reconnu par un jeton de visite, Journey::Replay passe remote: false ici (précision du 22h19) ; « déjà venu » reste faux.
    def due_kinds(site_tenant, visitor, remote: Current.kiosk_remote.present?)
      return [] if remote || site_tenant.nil? || visitor.nil? || !visitor.persisted?

      # `remote` déjà jugé ci-dessus (jeton depuis le téléphone : documents dus comptés).
      PolicySigning.pending(site_tenant, visitor, remote: false).map(&:kind).uniq
    end

    def for(due_kinds:, announced: false, returning: false, tenant: ActsAsTenant.current_tenant, locale: I18n.locale)
      { "announced" => announced, "returning" => returning, "photo_enabled" => tenant&.photo_enabled == true,
        "locale" => locale.to_s, "policy_due" => due_kinds.any? }
    end
  end
end
