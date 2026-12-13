# frozen_string_literal: true

module App
  module Admin
    # Écran « Envois » (INT-03) : e-mails de l'entité, statut, tentatives, motif d'échec (code seulement), 50 par page,
    # filtre par statut. Jamais de contenu ; destinataire masqué (m•••@domaine). Administrateur seulement.
    # Seule exception, en démonstration (Seuil::Demo, SMS remis par e-mail, ADR-0028 addendum du 27/11) : le texte d'un SMS
    # de démonstration (aperçu « Voir le SMS ») et le résultat de son relais réel (adresse masquée) ; l'e-mail de
    # démonstration tel que reçu (aperçu « Voir l'e-mail », DemoMail).
    class NotificationsController < BaseController
      PER_PAGE = 50
      MAX_PAGE = 100

      def index
        authorize current_tenant, :settings?
        scope = Notification.order(created_at: :desc, id: :desc)
        # Alertes de la liste de surveillance (SEC-02) : jamais visibles sans watchlist.manage (G5 PC1, MEDIUM).
        scope = scope.where.not(template: WatchlistVisibility::TEMPLATES) unless WatchlistVisibility.allowed?(pundit_user)
        scope = scope.where(status: params[:status]) if Notification::STATUSES.include?(params[:status].to_s)
        page = params[:page].to_i.clamp(1, MAX_PAGE)
        rows = scope.offset((page - 1) * PER_PAGE).limit(PER_PAGE + 1).includes(visit: :site).to_a
        render json: { notifications: rows.first(PER_PAGE).map { |n| row_json(n) }, page: page, more: rows.size > PER_PAGE,
                       counts: scope.unscope(:order).where(created_at: 7.days.ago..).group(:status).count }
      end

      private

      def row_json(notification)
        preview = demo_sms(notification)
        row = { template: notification.template, status: notification.status, attempts: notification.attempts, channel: notification.channel,
          recipient: mask(notification.recipient), error: notification.error.to_s.first(64).presence, created_at: notification.created_at,
          sent_at: notification.sent_at, simulated: notification.simulated }
        row[:cc] = notification.cc_addresses.map { |address| mask(address) } if notification.cc_addresses.any? # V2 point 11
        row[:demo_sms] = preview if preview
        mail = DemoMail.preview(notification, current_user)
        row[:demo_mail] = mail.merge("time_zone" => notification.visit&.site&.time_zone) if mail
        row[:frozen_links_expired] = true if frozen_links_expired?(notification)
        reminder = reminder_of(notification)
        row[:reminder] = reminder if reminder
        row
      end

      # Rappel de la veille du visiteur d'une invitation (V2 point 9, Axionyx 02/12) : envoyé (quand, par quel canal), prévu
      # (quand, par quel canal, et pourquoi pas par SMS), ou pourquoi il n'y en aura pas (ReminderStatus). Sur les lignes
      # d'invitation et de modification seulement ; visiteur retrouvé par son adresse parmi ceux de CETTE visite.
      INVITATION_ROWS = %w[visitor_mailer.invitation visitor_mailer.updated].freeze

      def reminder_of(notification)
        return nil unless INVITATION_ROWS.include?(notification.template) && notification.visit && notification.recipient.present?

        participation = notification.visit.visit_visitors.includes(:visitor).find { |vv| vv.visitor.email == notification.recipient }
        return nil if participation.nil?

        status = ReminderStatus.for(participation)
        status.merge(at: status[:at]&.iso8601).compact
      end

      # Jeu de démonstration recalé (DemoDateShift, décision d'Axionyx du 28/11 13h13) : un e-mail du jeu gelé d'une
      # visite PARTIE garde ses liens d'origine, échus ; l'écran le dit (affichage seul, rien renvoyé ni réécrit).
      # Les e-mails des visites attendues ou sur site sont, eux, réémis par le recalage (les anciens « replaced »).
      def frozen_links_expired?(notification)
        recaled_at = (@recaled_at ||= [ AuditEvent.where(action: DemoDateShift::ACTION).maximum(:occurred_at) ]).first
        recaled_at.present? && notification.channel == "email" && notification.status != "replaced" &&
          notification.visit&.status == "left" && notification.created_at <= recaled_at
      end

      # Aperçu d'un SMS de démonstration : en mode démonstration ET texte gardé seulement (jamais hors démonstration).
      def demo_sms(notification)
        return nil unless Seuil::Demo.enabled? && notification.channel == "sms" && notification.demo_body.present?

        { body: notification.demo_body, relay: notification.demo_relay,
          relayed_to: notification.demo_relay == "relayed" ? DemoSms.masked_email(notification.demo_email) : nil,
          time_zone: notification.visit&.site&.time_zone }
      end

      # E-mail : m•••@domaine ; numéro E.164 (SMS) : indicatif et deux derniers chiffres seulement (audit neutre du 26/11 :
      # un SMS s'affichait sans destinataire).
      def mask(address)
        value = address.to_s
        return "#{value.first(3)}•••#{value.last(2)}" if value.match?(/\A\+[1-9][0-9]{6,14}\z/)

        local, domain = value.split("@", 2)
        return nil if domain.blank?

        "#{local.first(1)}•••@#{domain}"
      end
    end
  end
end
