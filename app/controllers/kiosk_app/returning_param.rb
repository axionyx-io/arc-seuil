# frozen_string_literal: true

module KioskApp
  # Jeton scellé « returning » (V2-2) : la fiche d'une personne déjà venue, retrouvée par son e-mail exact
  # (KioskIdentification#returning), passée par la tablette aux écrans du parcours (règlements, consignes) et à l'arrivée
  # sans rendez-vous, jamais sous forme d'identifiant en clair. Le jeton est vérifié ici : finalité, échéance (15 min),
  # entité choisie, fiche encore au carnet. Refus : QrToken::Rejected (motif journalisé, kiosk.qr_rejected).
  module ReturningParam
    private

    def returning_token = params[:returning].presence&.to_s

    # Revue N7/m2 : renvoi de la tablette après un refus « autre personne » (jeton gardé) ; la fiche montrée ne dispense
    # alors de rien (règlements, consignes) ; le jeton reste vérifié (refus journalisé s'il ne vaut pas).
    def new_person? = ActiveModel::Type::Boolean.new.cast(params[:new_person]) == true

    # Fiche du jeton qui peut DISPENSER (règlement signé, consignes vues) : jamais pour une nouvelle personne.
    def dispensing_returning
      visitor = returning_visitor
      new_person? ? nil : visitor
    end

    # Fiche désignée par le jeton, ou nil sans jeton ; lève QrToken::Rejected si le jeton ne vaut pas ici.
    def returning_visitor
      return @returning_visitor if defined?(@returning_visitor)
      return @returning_visitor = nil if returning_token.nil?

      # Jamais depuis le téléphone (KIO-14 ; garde de sécurité du 27/11, MEDIUM 2 ; décision de 22h00, (1)).
      raise QrToken::Rejected, "remote" if Current.kiosk_remote

      payload = QrToken.verify!(returning_token, :returning)
      raise QrToken::Rejected, "tenant" unless payload.tenant_public_id == chosen_tenant.public_id

      @returning_visitor = Visitor.listed.find_by(public_id: payload.public_id) or raise QrToken::Rejected, "unknown"
    rescue QrToken::Rejected => e
      Seuil::Audit.record("kiosk.qr_rejected", subject: current_site, tenant: chosen_tenant, after: { "reason" => e.reason, "purpose" => "returning" })
      raise
    end
  end
end
