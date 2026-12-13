# frozen_string_literal: true

module Seuil
  # Échecs de connexion comptés par le CONTRÔLEUR (SECU-08 ; défaut cadré par Axionyx le 28/11 19h39) : Rack::Attack ne
  # connaît pas l'issue d'une requête, il comptait donc aussi les connexions et les codes RÉUSSIS par adresse IP (le 11e
  # code d'une entreprise derrière une seule adresse était bloqué 15 min). Ici, seul un ÉCHEC (mot de passe ou code faux)
  # incrémente ; les règles « app/login/ip », « app/login/login » et « app/otp/ip » de config/initializers/rack_attack.rb
  # refusent (429) dès que le compteur de la fenêtre atteint sa limite. Compteurs dans le magasin de Rack::Attack (repli
  # d'authentification de Seuil::RateLimitStore en cas de panne du cache), par fenêtre fixe comme Rack::Attack ; la clé
  # porte une adresse ou un identifiant de connexion, jamais journalisée.
  module LoginFailures
    RULES = {
      "app/login/ip" => ->(max) { max * 6 },   # 30 mots de passe faux / 15 min / adresse (force brute multi-comptes)
      "app/login/login" => ->(max) { max },    # 5 mots de passe faux / 15 min / compte
      "app/otp/ip" => ->(max) { max * 6 }      # 30 codes faux / 15 min / adresse ; par compte : suspension à 10
    }.freeze

    module_function

    def period = Seuil.config[:login][:lock_period_minutes].minutes.to_i

    def limit(rule) = RULES.fetch(rule).call(Seuil.config[:login][:max_attempts])

    # Réservation d'un essai AVANT qu'il soit jugé : incrément ATOMIQUE du magasin,
    # qui rend la nouvelle valeur ; vrai (refus) si elle dépasse la limite. Lire puis incrémenter après le jugement
    # laissait des essais simultanés passer tous le contrôle. Un essai jugé JUSTE rend sa place (release!) : rien ne
    # recompte les succès ; un essai faux la garde (c'est l'échec compté).
    def reserve!(rule, discriminator) = reserve(rule, discriminator) != :ok

    # :ok (place prise), :refused (limite dépassée) ou :unavailable (magasin indisponible : échec fermé de
    # Seuil::RateLimitStore, qui répond « plein » ; décision d'Axionyx du 28/11 23h22 : le contrôleur refuse alors tout
    # compte SAUF le compte local de secours, dont le verrou durable est en base principale, users.failed_logins/locked_at).
    UNAVAILABLE_ENV = "seuil.rate_limit_unavailable"

    def reserve(rule, discriminator)
      return :ok if discriminator.blank?

      now = Time.now.to_i
      value = Rack::Attack.cache.store.increment(key(rule, discriminator, now), 1, expires_in: period - (now % period) + 1).to_i
      return :unavailable if value >= Seuil::RateLimitStore::AuthCounters::FULL

      value > limit(rule) ? :refused : :ok
    end

    # Jamais sous zéro (fenêtre passée entre la réservation et le jugement : la place rendue n'en crée pas une de plus).
    def release!(rule, discriminator)
      return if discriminator.blank?

      now = Time.now.to_i
      name = key(rule, discriminator, now)
      expires_in = period - (now % period) + 1
      value = Rack::Attack.cache.store.increment(name, -1, expires_in: expires_in)
      Rack::Attack.cache.store.write(name, 0, expires_in: expires_in) if value.to_i.negative?
    end

    # Échec compté hors réservation (spec, outils) : même incrément.
    def failed!(rule, discriminator) = reserve!(rule, discriminator)

    def count(rule, discriminator) = Rack::Attack.cache.store.read(key(rule, discriminator, Time.now.to_i)).to_i


    def reset!(rule, discriminator)
      Rack::Attack.cache.store.delete(key(rule, discriminator, Time.now.to_i)) if discriminator.present?
    end

    # Même forme que les clés de Rack::Attack (préfixe, fenêtre, règle) : repli d'authentification de RateLimitStore.
    def key(rule, discriminator, now) = "#{Rack::Attack.cache.prefix}:#{now / period}:#{rule}-failures:#{discriminator}"
  end
end
