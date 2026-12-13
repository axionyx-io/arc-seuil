# frozen_string_literal: true

# Limitation de débit (SECU-08) : connexion, API et kiosque. Les compteurs vivent dans Rails.cache (Solid Cache en
# production) derrière Seuil::RateLimitStore : une panne de la base du cache bascule sur un compteur en mémoire du
# processus, jamais une arrivée ou une connexion en 500, jamais une limitation supprimée (résilience, 14/11/2026). En
# test, où le cache applicatif est désactivé : mémoire (spec/requests/resilience/cache_outage_spec.rb pose Solid Cache).
if Rails.env.test?
  Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
else
  # to_prepare : Seuil::RateLimitStore est chargé par Zeitwerk (lib/), jamais pendant l'initialisation.
  Rails.application.config.to_prepare { Rack::Attack.cache.store = Seuil::RateLimitStore.build }
end

login_limits = Seuil.config[:login]

# Connexion et second facteur : seuls les ÉCHECS comptent (Seuil::LoginFailures, incrémenté par le contrôleur ; défaut
# cadré par Axionyx le 28/11 19h39 : les succès comptaient aussi, d'où un blocage au 11e code derrière une seule adresse).
# Par compte : 5 mots de passe faux / 15 min (SECU-08) ; par adresse IP : 30, seuil large car un accueil ou un site
# entier sort souvent derrière une seule adresse (NAT) ; il vise la force brute multi-comptes. Chaque essai RÉSERVE sa
# place par un incrément atomique avant d'être jugé (G5 finale d'Axionyx, 28/11 22h49 : des essais simultanés passaient
# tous un compteur lu avant et incrémenté après) ; le contrôleur rend la place d'un essai jugé juste. « limit: 0 » : la
# règle refuse la requête dont la réservation dépasse la limite (Rack::Attack ne compte ici que les refus).
# Magasin indisponible (échec fermé) : la règle ne refuse pas elle-même, elle le note dans la requête ; le contrôleur
# refuse en 429 tout compte sauf le compte local de secours, qui ne connaît pas le
# compte avant d'avoir lu l'identifiant ou l'état intermédiaire du second facteur.
LOGIN_FAILURE_RULE = lambda do |rule, discriminator|
  Rack::Attack.throttle(rule, limit: 0, period: login_limits[:lock_period_minutes].minutes) do |req|
    key = discriminator.call(req)
    next unless key

    case Seuil::LoginFailures.reserve(rule, key)
    when :refused then key
    when :unavailable
      req.env[Seuil::LoginFailures::UNAVAILABLE_ENV] = true
      nil
    end
  end
end
LOGIN_FAILURE_RULE.call("app/login/ip", ->(req) { req.ip if req.path == "/app/session" && req.post? })
LOGIN_FAILURE_RULE.call("app/login/login", lambda do |req|
  req.params.dig("session", "login").to_s.strip.downcase.presence if req.path == "/app/session" && req.post?
end)

# Connexion unique (INT-09). Départ (adresse tapée, d'où la découverte des domaines, risque accepté par Axionyx le
# 14/11 à cette condition) : MÊMES limites que la connexion, par adresse IP et par adresse e-mail, remises à zéro par une
# connexion réussie. Retours du fournisseur (callback OIDC, ACS et relais SAML) : garde-fou large contre l'abus, une
# connexion normale en fait deux ou trois.
Rack::Attack.throttle("app/sso/ip", limit: login_limits[:max_attempts] * 6, period: login_limits[:lock_period_minutes].minutes) do |req|
  req.ip if req.path == "/app/sso" && req.post?
end

Rack::Attack.throttle("app/sso/email", limit: login_limits[:max_attempts], period: login_limits[:lock_period_minutes].minutes) do |req|
  req.params["email"].to_s.strip.downcase.first(254).presence if req.path == "/app/sso" && req.post?
end

Rack::Attack.throttle("app/sso/return/ip", limit: 60, period: 1.minute) do |req|
  req.ip if (req.post? && %w[/app/sso/saml/acs /app/sso/saml/finish].include?(req.path)) || (req.get? && req.path == "/app/sso/callback")
end

# Codes faux par adresse (30 / 15 min), en plus de la suspension du compte à 10 codes faux : un code juste ne
# consomme rien.
LOGIN_FAILURE_RULE.call("app/otp/ip", ->(req) { req.ip if %w[/app/session/verify_otp /app/session/confirm_enrollment].include?(req.path) && req.post? })

Rack::Attack.throttle("kiosk/activate/ip", limit: 10, period: 1.minute) do |req|
  req.ip if req.path == "/kiosk/activate" && req.post?
end

Rack::Attack.throttle("api/token", limit: 300, period: 1.minute) do |req|
  if req.path.start_with?("/api/")
    token = req.get_header("HTTP_AUTHORIZATION").to_s.delete_prefix("Bearer ").strip
    token.present? ? Digest::SHA256.hexdigest(token) : req.ip
  end
end

# Supervision des files (DISP-06) : jeton d'exploitation ; une sonde interroge au plus quelques fois par minute.
Rack::Attack.throttle("up/jobs/ip", limit: 30, period: 1.minute) do |req|
  req.ip if req.path == "/up/jobs"
end

# Rapports de violation de la CSP : 30 par minute et par adresse (une page en erreur en envoie plusieurs). En
# développement, 600 : un robot qui parcourt toutes les vues depuis une seule adresse ne prend jamais un 429 muet qui
# masquerait la violation elle-même.
Rack::Attack.throttle("csp-reports/ip", limit: Rails.env.development? ? 600 : 30, period: 1.minute) do |req|
  req.ip if req.path == "/csp-reports" && req.post?
end

# Discriminant des limites du kiosque : session sur téléphone (KIO-14, en-tête X-Seuil-Remote) → empreinte de son jeton,
# quelle que soit l'adresse (revue sécurité 8495119, MEDIUM : en changeant d'adresse, le téléphone énumérait l'annuaire
# sans borne) ; sinon cookie d'appareil (ou aperçu) ; sinon adresse IP.
KIOSK_LIMIT_KEY = lambda do |req, preview: true|
  remote = req.get_header("HTTP_X_SEUIL_REMOTE").presence
  next "remote:#{Digest::SHA256.hexdigest(remote)}" if remote

  device = req.cookies["seuil_kiosk_device"].presence || (preview ? req.get_header("HTTP_X_SEUIL_PREVIEW").presence : nil)
  device ? Digest::SHA256.hexdigest(device) : req.ip
end
# Toute requête qui se dit « téléphone » (X-Seuil-Remote, ou le lien /visit/kiosk) : 120 par minute et par adresse, EN
# PLUS des limites par jeton ci-dessous (revue sécurité 8495119, MEDIUM-2 : un jeton inventé à chaque requête donnait
# un compteur neuf à chaque fois).
Rack::Attack.throttle("kiosk/remote/ip", limit: 120, period: 1.minute) do |req|
  req.ip if req.get_header("HTTP_X_SEUIL_REMOTE").present? || req.path == "/visit/kiosk"
end
# Recherches au kiosque (KIO-09) : 30 par minute et par appareil (empreinte du cookie d'appareil, sinon IP).
KIOSK_SEARCH_PATHS = %w[/kiosk/hosts /kiosk/policies].freeze
Rack::Attack.throttle("kiosk/search/device", limit: 30, period: 1.minute) do |req|
  KIOSK_LIMIT_KEY.call(req) if KIOSK_SEARCH_PATHS.include?(req.path)
end
# Identification par e-mail (V2-2, V2-3 : rendez-vous, départ, « déjà venu·e ») : 10 par minute et par appareil, téléphone
# compris ; une adresse se tape en entier et se valide, une rafale ne peut être qu'une énumération.
KIOSK_IDENTIFY_PATHS = %w[/kiosk/arrivals/by_email /kiosk/departures/by_email /kiosk/returning].freeze
Rack::Attack.throttle("kiosk/identify/device", limit: 10, period: 1.minute) do |req|
  KIOSK_LIMIT_KEY.call(req) if req.post? && KIOSK_IDENTIFY_PATHS.include?(req.path)
end
# Règlements et consignes d'un visiteur sans rendez-vous (KIO-05, KIO-12) : la tablette y joint l'identité saisie pour
# la correspondance forte (audit neutre du 26/11) ; 20 par minute et par appareil, téléphone compris (revue sécurité du
# 27/11, MEDIUM 2 : /kiosk/safety n'avait que la limite large par adresse).
Rack::Attack.throttle("kiosk/screens/device", limit: 20, period: 1.minute) do |req|
  KIOSK_LIMIT_KEY.call(req) if req.post? && %w[/kiosk/safety /kiosk/policies].include?(req.path)
end
# Enregistrements d'arrivée au kiosque (relecture b07) : 10 par minute et par appareil.
Rack::Attack.throttle("kiosk/arrival/device", limit: 10, period: 1.minute) do |req|
  if req.post? && %w[/kiosk/check_ins /kiosk/presence_check /kiosk/arrivals /kiosk/arrivals/lookup /kiosk/departures
                          /kiosk/identification/confirm].include?(req.path)
    KIOSK_LIMIT_KEY.call(req)
  end
end
# Étiquettes et accès Wi-Fi au kiosque (REC-07, NOT-03) : 40 par minute et par appareil (le récapitulatif interroge
# l'accès Wi-Fi toutes les 2 s pendant 15 s).
Rack::Attack.throttle("kiosk/label/device", limit: 40, period: 1.minute) do |req|
  KIOSK_LIMIT_KEY.call(req, preview: false) if %w[/kiosk/label /kiosk/wifi].include?(req.path)
end
# Import d'une liste de visiteurs (VIS-07, relecture b18) : 10 par heure et par session.
Rack::Attack.throttle("app/visits/import", limit: 10, period: 1.hour) do |req|
  Digest::SHA256.hexdigest(req.cookies["seuil_session"].to_s) if req.post? && req.path == "/app/visits/import"
end
# Import d'un carnet d'adresses (guide de migration SaaS, Q-L3-17) : 30 par heure et par session, soit 15 fichiers de
# 500 lignes (aperçu puis application), 7 500 fiches par heure.
Rack::Attack.throttle("app/visitors/import", limit: 30, period: 1.hour) do |req|
  Digest::SHA256.hexdigest(req.cookies["seuil_session"].to_s) if req.post? && req.path == "/app/visitors/import"
end
# Renvoi d'une invitation (NOT-02, relecture b15) : 3 par heure, par session et par visite.
Rack::Attack.throttle("app/visits/invitation", limit: 3, period: 1.hour) do |req|
  if req.post? && req.path.match?(%r{\A/app/visits/[^/]+/invitation\z})
    session = req.cookies["seuil_session"].to_s
    "#{Digest::SHA256.hexdigest(session)}:#{req.path}"
  end
end
# Lien du visiteur depuis la fiche de visite : 60 par heure, par session et par visite (copies et
# ouvertures de quelques visiteurs et finalités).
Rack::Attack.throttle("app/visits/visitor_link", limit: 60, period: 1.hour) do |req|
  if req.post? && req.path.match?(%r{\A/app/visits/[^/]+/visitor_link\z})
    session = req.cookies["seuil_session"].to_s
    "#{Digest::SHA256.hexdigest(session)}:#{req.path}"
  end
end
# Lecture du carnet d'adresses (VIS-10, PC3) : 60 par minute et par session, contre l'aspiration du carnet.
Rack::Attack.throttle("app/visitors/session", limit: 60, period: 1.minute) do |req|
  Digest::SHA256.hexdigest(req.cookies["seuil_session"].to_s) if req.get? && req.path.start_with?("/app/visitors")
end
# Modification ou annulation d'une visite (VIS-08, relecture b19) : 10 par heure, par session et par visite.
Rack::Attack.throttle("app/visits/change", limit: 10, period: 1.hour) do |req|
  if (req.patch? || req.put? || req.delete?) && req.path.match?(%r{\A/app/visits/[^/]+\z})
    "#{Digest::SHA256.hexdigest(req.cookies["seuil_session"].to_s)}:#{req.path}"
  end
end
# Registre, présents, exports et poste d'accueil (lot 2, G5 PC1) : par session, contre l'aspiration d'un registre
# partagé et la multiplication des exports. La vue « Sur site » interroge au plus toutes les 5 s (12 / min).
APP_SESSION_KEY = ->(req) { Digest::SHA256.hexdigest(req.cookies["seuil_session"].to_s) }
# « Envoyer maintenant (démonstration) » d'un export programmé (STA-06, ordre d'Axionyx du 28/11) :
# chaque appel envoie un vrai e-mail. 3 envois par UTILISATEUR et par 10 minutes : la session est résolue en compte (une
# reconnexion ne remet pas le compteur à zéro) ; sans session valide, l'empreinte du cookie (le contrôleur refusera).
SEND_NOW_PATH = %r{\A/app/scheduled_exports/[^/]+/send_now\z}
Rack::Attack.throttle("app/scheduled_exports/send_now/user", limit: 3, period: 10.minutes) do |req|
  next unless req.post? && req.path.match?(SEND_NOW_PATH)

  token = ActionDispatch::Request.new(req.env).cookie_jar.signed[:seuil_session]
  user_id = token.present? ? Session.authenticate(token)&.user_id : nil
  user_id ? "user:#{user_id}" : APP_SESSION_KEY.call(req)
end
Rack::Attack.throttle("app/registry/session", limit: 60, period: 1.minute) do |req|
  APP_SESSION_KEY.call(req) if req.get? && req.path == "/app/registry"
end
Rack::Attack.throttle("app/presence/session", limit: 120, period: 1.minute) do |req|
  APP_SESSION_KEY.call(req) if req.get? && req.path == "/app/presence"
end
# Un export se demande par l'extension, par ?format= ou par l'en-tête Accept (G5 de contrôle du PC1) : les trois comptent.
# Journal d'audit (ADM-10) : même règle pour son export CSV, et pour la vérification de la chaîne (coûteuse).
EXPORT_REQUEST = lambda do |req|
  next false unless req.get?
  next true if req.path.match?(%r{\A/app/(presence\.(pdf|csv)|audit_events\.csv|audit_events/verification|statistics\.csv)\z}i)
  next false unless [ "/app/presence", "/app/audit_events", "/app/statistics" ].include?(req.path)

  req.params["format"].to_s.match?(/\A(pdf|csv)\z/i) || req.get_header("HTTP_ACCEPT").to_s.match?(%r{application/pdf|text/csv}i)
end
Rack::Attack.throttle("app/exports/session", limit: 10, period: 10.minutes) do |req|
  APP_SESSION_KEY.call(req) if EXPORT_REQUEST.call(req)
end
# Liste d'urgence en PDF (URG-05) : impression et copie hors ligne renouvelée toutes les 15 min, par site.
Rack::Attack.throttle("app/emergency_pdf/session", limit: 30, period: 10.minutes) do |req|
  APP_SESSION_KEY.call(req) if req.get? && req.path == "/app/emergency.pdf"
end
Rack::Attack.throttle("app/check_ins/session", limit: 60, period: 1.minute) do |req|
  APP_SESSION_KEY.call(req) if req.path.start_with?("/app/check_ins")
end
# Jetons d'aperçu du kiosque (ADM-08, PC1) : chaque refus est journalisé, on borne donc les essais. Ouverture de
# l'aperçu ou de la tablette simulée : 30 par minute et par adresse ; appels portant le jeton (l'éditeur du Studio qui
# joue la tablette, contrôle de code m8) : 300, comme l'API. Le jeton est signé, il ne se devine pas : la borne sert
# à ne pas inonder le journal de refus.
Rack::Attack.throttle("kiosk/preview/ip", limit: 30, period: 1.minute) do |req|
  req.ip if req.path.start_with?("/kiosk/preview/", "/kiosk/design/")
end
Rack::Attack.throttle("kiosk/preview_calls/ip", limit: 300, period: 1.minute) do |req|
  req.ip if req.get_header("HTTP_X_SEUIL_PREVIEW").present? && !req.path.start_with?("/kiosk/preview/", "/kiosk/design/")
end
# Signatures par lien (VIS-05, relecture b16) : 10 par heure et par jeton, 10 par minute et par adresse.
Rack::Attack.throttle("visit/signatures/token", limit: 10, period: 1.hour) do |req|
  match = req.post? && req.path.match(%r{\A/visit/([^/]+)/(signatures|tasks)\z})
  Digest::SHA256.hexdigest(match[1]) if match
end
# Annulation par le visiteur (VIS-08, relecture b19) : 10 par heure et par jeton.
Rack::Attack.throttle("visit/cancellation/token", limit: 10, period: 1.hour) do |req|
  match = req.post? && req.path.match(%r{\A/visit/([^/]+)/cancellation\z})
  Digest::SHA256.hexdigest(match[1]) if match
end
# Questionnaire de pré-visite (VIS-13, G5 du 13/11) : un envoi refusé ne consomme pas le lien ; on borne donc les
# envois de documents : 10 par heure et par jeton, 10 par minute et par adresse.
Rack::Attack.throttle("visit/questionnaire/token", limit: 10, period: 1.hour) do |req|
  match = req.post? && req.path.match(%r{\A/visit/([^/]+)/questionnaire\z})
  Digest::SHA256.hexdigest(match[1]) if match
end
Rack::Attack.throttle("visit/questionnaire/ip", limit: 10, period: 1.minute) do |req|
  req.ip if req.post? && req.path.match?(%r{\A/visit/[^/]+/questionnaire\z})
end
Rack::Attack.throttle("visit/signatures/ip", limit: 10, period: 1.minute) do |req|
  req.ip if req.post? && req.path.match?(%r{\A/visit/[^/]+/signatures\z})
end
# Pass Wallet (OPT-03, revue secu ca51992 LOW-3) : chaque appel signe en RSA et fabrique une archive ; 10 par heure et
# par jeton, 10 par minute et par adresse.
Rack::Attack.throttle("visit/wallet/token", limit: 10, period: 1.hour) do |req|
  match = req.get? && req.path.match(%r{\A/visit/wallet/([^/]+)/(?:apple|google)\z})
  Digest::SHA256.hexdigest(match[1]) if match
end
Rack::Attack.throttle("visit/wallet/ip", limit: 10, period: 1.minute) do |req|
  req.ip if req.get? && req.path.match?(%r{\A/visit/wallet/[^/]+/(?:apple|google)\z})
end
Rack::Attack.throttle("visit/link/ip", limit: 60, period: 1.minute) do |req|
  req.ip if req.path.start_with?("/visit/")
end

# Une connexion réussie remet les compteurs de ce compte et de cette adresse à zéro : le verrou compte les
# échecs (SECU-08), pas les connexions normales d'une réceptionniste dans le quart d'heure.
module Rack
  class Attack
    # Connexion réussie : seuls les échecs DE CE COMPTE sont remis à zéro ; ceux de l'adresse restent (un compte connu
    # ne doit pas effacer la force brute menée sur d'autres ; la place réservée par l'essai juste est rendue par le
    # contrôleur). Levée manuelle (seuil:recette:unlock) : les deux.
    # Rend le nombre de compteurs effectivement effacés (journal de seuil:recette:unlock).
    def self.reset_login_counters!(login:, ip:, include_ip: false)
      cleared = login.present? && Seuil::LoginFailures.reset!("app/login/login", login.to_s.strip.downcase) ? 1 : 0
      return cleared unless include_ip && ip.present?

      cleared + %w[app/login/ip app/otp/ip].count { |rule| Seuil::LoginFailures.reset!(rule, ip) }
    end

    # Connexion unique réussie (INT-09) : même règle, compteurs du départ par adresse e-mail et par adresse IP.
    def self.reset_sso_counters!(email:, ip:)
      period = Seuil.config[:login][:lock_period_minutes].minutes
      cache.reset_count("app/sso/email:#{email.to_s.strip.downcase}", period) if email.present?
      cache.reset_count("app/sso/ip:#{ip}", period) if ip.present?
    end
  end
end

# Formulaire de connexion (HTML) bloqué : page lisible en FR/DE/EN avec la vraie durée, et sa propre CSP (style de la
# page autorisé par empreinte, comme les autres pages de public/) ; partout ailleurs (API, kiosque, appels JSON) : JSON.
LOCKED_PAGE = Rails.root.join("public/429.html").read.freeze

Rack::Attack.throttled_responder = lambda do |request|
  retry_after = request.env["rack.attack.match_data"][:period]
  if request.env["rack.attack.matched"].to_s.start_with?("app/login", "app/otp", "app/sso") && request.get_header("HTTP_ACCEPT").to_s.include?("text/html")
    page = LOCKED_PAGE.gsub(%r{<span data-minutes>\d+</span>}, "<span data-minutes>#{(retry_after / 60.0).ceil}</span>")
    next [ 429, { "content-type" => "text/html; charset=utf-8", "retry-after" => retry_after.to_s, "cache-control" => "no-store",
                  "content-security-policy" => Seuil::StaticHeaders.csp(Rails.public_path.to_s) }, [ page ] ]
  end

  # Activation d'une tablette depuis sa page : la page d'activation dit d'attendre, jamais du JSON.
  if request.env["rack.attack.matched"] == "kiosk/activate/ip" && request.get_header("HTTP_ACCEPT").to_s.include?("text/html")
    status, headers, body = KioskApp::ActivationsController.action(:throttled).call(request.env)
    next [ status, headers.merge("retry-after" => retry_after.to_s), body ]
  end

  # Borne : délai RESTANT de la fenêtre en cours, pas sa durée entière, pour que la
  # tablette réessaie seule au bon moment (KioskApp, scan_errors.ts). Back-office et pages de visite (lot RELIQUAT R1,
  # 09/12) : même délai restant, que l'écran redit « réessayez dans N min » (une fiche de visite limitée disait 60 min
  # quelle que soit l'heure du blocage). Connexion, double authentification et SSO gardent leur durée de verrou.
  matched = request.env["rack.attack.matched"].to_s
  if matched.start_with?("kiosk/", "visit/") || (matched.start_with?("app/") && !matched.start_with?("app/login", "app/otp", "app/sso"))
    data = request.env["rack.attack.match_data"]
    retry_after = [ data[:period].to_i - (data[:epoch_time].to_i % data[:period].to_i), 1 ].max
  end
  [ 429, { "content-type" => "application/json", "retry-after" => retry_after.to_s },
    [ { error: "too_many_requests", retry_after: retry_after }.to_json ] ]
end

ActiveSupport::Notifications.subscribe("throttle.rack_attack") do |_name, _start, _finish, _id, payload|
  req = payload[:request]
  next unless req.env["rack.attack.matched"].to_s.start_with?("app/login", "app/otp", "app/sso")

  Seuil::Audit.record("session.locked", actor: req.params.dig("session", "login").presence || "unknown", tenant: nil,
                                        ip: req.ip, user_agent: req.user_agent,
                                        after: { "rule" => req.env["rack.attack.matched"] })
rescue StandardError => e
  Rails.logger.warn("audit session.locked impossible : #{e.class}")
end
