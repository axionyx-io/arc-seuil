# frozen_string_literal: true

require "net/http"

# Relais RÉEL d'un SMS de démonstration par l'API arc-notifications d'Axionyx (refonte visuelle 27/11, point 18 ; ADR-0028,
# addendum) : un vrai e-mail vers l'adresse de la personne, seulement si elle est dans la liste blanche (revérifiée ici :
# une adresse sortie de la liste entre-temps n'atteint jamais l'API). Appel HTTP seulement (aucun code d'Axionyx importé),
# en job ; délais courts (ouverture 3 s, lecture 5 s) ; aucune reprise : un échec (réseau, délai, 401, 402, « failed »…)
# laisse l'e-mail dans la boîte de démonstration et la ligne dit le motif (code court, jamais le jeton). Réussi seulement
# si HTTP 2xx ET status « sent » ou « delivered » ET channel « email ».
class DemoSmsRelayJob < ApplicationJob
  queue_as :default

  OPEN_TIMEOUT = 3
  READ_TIMEOUT = 5
  SUCCESS = %w[sent delivered].freeze
  NETWORK = [ Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH, Errno::ENETUNREACH, SocketError, OpenSSL::SSL::SSLError,
              EOFError, IOError ].freeze

  def perform(notification)
    return unless Seuil::Demo.enabled? && notification.channel == "sms"
    # Réclamation atomique « pending → sending » : un job rejoué n'envoie jamais deux fois.
    return unless Notification.where(id: notification.id, demo_relay: "pending").update_all(demo_relay: "sending", updated_at: Time.current) == 1 # rubocop:disable Rails/SkipsModelValidations

    notification.reload
    result = relay(notification)
    notification.update!(demo_relay: result)
    Seuil::Audit.record("notification.demo_relayed", actor: "demo_relay", subject: notification,
                                                     after: { "template" => notification.template, "result" => result })
  end

  # Résultat d'un appel : code court (liste fermée de DemoSms::RELAY_CODES, « failed_http_<code> » compris), statut HTTP,
  # réponse JSON (message_id, status, channel… ; jamais renvoyée telle quelle à l'écran) et durée.
  Result = Data.define(:verdict, :http_status, :payload, :ms)

  # Appel RÉEL de l'API arc-notifications (partagé par le job et par le relais de contrôle
  # de la recette, pour que l'envoi de contrôle passe par le même code). Liste blanche
  # revérifiée ICI : une adresse hors liste n'atteint jamais le réseau. HTTPS exigé, clé dédiée préférée au jeton.
  def self.post_email(email:, subject:, body:, idempotency_key:, config: DemoSms.settings, channel: "email")
    return Result.new(verdict: "not_listed", http_status: nil, payload: nil, ms: nil) unless DemoSms.allowlisted?(email)

    base = config[:url].to_s
    if base.blank? || (config[:api_key].blank? && config[:token].blank?) || URI(base).scheme != "https"
      return Result.new(verdict: "failed_unconfigured", http_status: nil, payload: nil, ms: nil)
    end

    uri = URI("#{base.delete_suffix('/')}/send")
    request = Net::HTTP::Post.new(uri)
    request["Content-Type"] = "application/json"
    request["Accept"] = "application/json"
    # Clé d'API DÉDIÉE à la démo (décision D3 d'Axionyx du 27/11 : e-mail seul), préférée au jeton de service.
    if config[:api_key].present?
      request["X-Api-Key"] = config[:api_key].to_s
    else
      request["X-Arc-Notifications-Token"] = config[:token].to_s
    end
    request["X-Idempotency-Key"] = idempotency_key
    request.body = JSON.generate(channel: channel, to: [ email ], subject: subject, body: body)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    response = Seuil::Http.start(uri, mode: :operator, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) { |http| http.request(request) }
    ms = log(response.code, started)
    verdict, payload = verdict(response)
    Result.new(verdict: verdict, http_status: response.code.to_i, payload: payload, ms: ms)
  rescue Net::OpenTimeout, Net::ReadTimeout, Errno::ETIMEDOUT, Timeout::Error => e
    Result.new(verdict: "failed_timeout", http_status: nil, payload: nil, ms: log(e.class.name.demodulize, started))
  rescue *NETWORK => e
    Result.new(verdict: "failed_network", http_status: nil, payload: nil, ms: log(e.class.name.demodulize, started))
  rescue URI::Error
    Result.new(verdict: "failed_unconfigured", http_status: nil, payload: nil, ms: nil)
  end

  def self.verdict(response)
    code = response.code.to_i
    return [ "failed_http_#{code}", nil ] unless code.between?(200, 299)

    data = JSON.parse(response.body.to_s)
    return [ "failed_status", nil ] unless data.is_a?(Hash)

    [ SUCCESS.include?(data["status"].to_s) && data["channel"].to_s == "email" ? "relayed" : "failed_status", data ]
  rescue JSON::ParserError
    [ "failed_status", nil ]
  end

  # Journal : statut et durée seulement (jamais l'adresse, le texte ni le jeton). Rend la durée en ms.
  def self.log(status, started)
    ms = started ? ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round : nil
    Rails.logger.info({ event: "demo_sms.relay", status: status.to_s, ms: ms }.to_json)
    ms
  end

  private

  def relay(notification)
    self.class.post_email(email: notification.demo_email.to_s, subject: DemoSms.relay_subject(notification), body: DemoSms.relay_text(notification),
                          idempotency_key: "seuil-demo-sms-#{notification.id}-#{notification.created_at.to_i}").verdict
  end
end
