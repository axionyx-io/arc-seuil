# frozen_string_literal: true

module KioskApp
  # Règlements à signer pour ce visiteur (KIO-05) : pour un pré-annoncé, d'après son jeton d'arrivée ; pour un
  # visiteur sans rendez-vous, selon la MÊME règle que l'arrivée (dispense sur correspondance forte seulement : nom ET
  # e-mail, relecture b09), pour que l'écran vienne à sa place et que l'arrivée ne soit jamais refusée ensuite (audit
  # neutre du 26/11). Révise la G5 du 13/11 (LOW 1, révision acceptée le 27/11) : le refus « signature » de
  # l'arrivée révélait déjà la même chose ; 20 par minute et par appareil, jamais depuis le téléphone, aucun nom renvoyé.
  # Texte rendu par SafeMarkdown dans la langue du visiteur ; liste vide si tout est déjà signé. Débit limité.
  class PoliciesController < BaseController
    include TenantScoped
    include ReturningParam
    include WalkInAnswers

    allow_preview :pending
    allow_remote :pending # KIO-14

    rescue_from QrToken::Rejected do
      render json: { error: "not_found" }, status: :not_found
    end

    # Pré-annoncé : par son jeton. Sans rendez-vous : type et saisie (identité, réponses) obligatoires, pour rendre
    # EXACTEMENT les documents que l'arrivée exigera et enregistrera (chemin servi + documents dus, V2-14 / E4).
    def pending
      stale = false
      policies = if params[:token].present?
        KioskAnnouncedArrival.new(site: current_site, kiosk: current_kiosk, tenant: chosen_tenant, token: params[:token]).policies_to_sign
      elsif params[:visitor_type].blank?
        stale = true
        unknown_type_policies
      else
        walk_in_policies
      end
      # Texte dans la langue du visiteur s'il existe, sinon dans la langue de référence, et ce repli lui est DIT (geste réel
      # du 02/12, mineur). Le titre reste celui de sa langue : c'est lui que couvre l'empreinte signée au kiosque
      # (PolicySigning, content_sha256(@locale)) ; l'aligner sur le lien à l'avance relève de Qf (lot B, règle 5).
      json = { policies: policies.map { |p|
        shown = p.shown_locale(I18n.locale)
        { id: p.public_id, version: p.version, kind: p.kind, title: p.title, html: p.html(shown, kiosk: true), locale: shown, fallback: shown != I18n.locale.to_s }
      } }
      render json: stale ? json.merge(config_stale: true) : json
    end

    private

    # Tablette chargée avant la V2-14 (elle n'envoie pas le type) : jamais d'erreur, jamais MOINS que ce que l'arrivée
    # exigera. Tout ce qui est en attente sur ce site pour ce visiteur (même dispense que l'arrivée) contient les documents
    # de n'importe quel chemin ; la réponse dit à la tablette de recharger sa configuration au retour à l'accueil.
    def unknown_type_policies
      identity = Current.kiosk_remote ? {} : walk_in_identity
      # Déjà venu·e (V2-2, lot A) : la fiche du jeton dispense comme à l'arrivée, sauf si l'identité tapée en reconnaît une
      # autre (ReturningIdentity) ; jamais depuis le téléphone.
      returning = Current.kiosk_remote ? nil : ReturningIdentity.keep(dispensing_returning, identity, site: current_site)
      PolicySigning.pending(chosen_site_tenant, returning || (identity["last_name"].present? ? Visitor.match_strong(identity) : nil))
    end

    def walk_in_policies
      visitor_type = Journey::Listing.find!(params.expect(:visitor_type), chosen_site_tenant)
      replay, _form, strong, site_tenant = KioskArrival.replay_for(site: current_site, visitor_type: visitor_type,
                                                                   answers: walk_in_answers(visitor_type), remote: Current.kiosk_remote.present?,
                                                                   returning: Current.kiosk_remote ? nil : dispensing_returning)
      replay.policies_to_sign(site_tenant, strong)
    end
  end
end
