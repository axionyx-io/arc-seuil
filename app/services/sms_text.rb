# frozen_string_literal: true

# Textes des SMS (NOT-07, NOT-04) : liste blanche fermée, rendus dans la langue de la notification. Contenu minimal :
# entité, date, heure et site pour un rappel ; réseau, code et échéance pour le Wi-Fi ; consigne fixe pour une
# évacuation, qui dit « EXERCICE » dès le début pendant un exercice (relecture du PDF du 28/11, 3.10). Jamais le nom d'un visiteur ni de l'hôte, le motif, une photo ou un règlement ; 320 caractères au plus
# (deux segments), contrôlé par l'adaptateur.
module SmsText
  TEMPLATES = %w[sms.visit_reminder sms.wifi sms.evacuation].freeze

  module_function

  def render(template, params, locale:)
    raise ArgumentError, "gabarit SMS inconnu" unless TEMPLATES.include?(template)

    params = params.to_h.symbolize_keys
    I18n.with_locale(locale) { I18n.t(key(template, params), **values(template, params)) }
  end

  # Exercice d'évacuation (URG-04) : texte propre, jamais confondu avec une vraie alerte.
  def key(template, params)
    template == "sms.evacuation" && params[:drill] ? "sms.evacuation_drill" : template
  end

  def values(template, params)
    case template
    when "sms.visit_reminder"
      visit = params.fetch(:visit_visitor).visit
      { tenant: visit.tenant.name, when: I18n.l(visit.scheduled_at.in_time_zone(visit.site.zone), format: :short), site: visit.site.name }
    when "sms.wifi"
      credential = params.fetch(:wifi_credential)
      { ssid: credential.ssid, code: credential.password, until: credential.valid_until.in_time_zone(credential.check_in.site.zone).strftime("%H:%M") }
    when "sms.evacuation"
      { site: params.fetch(:site).name }
    end
  end
end
