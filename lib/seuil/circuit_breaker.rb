# frozen_string_literal: true

module Seuil
  # Coupe-circuit d'une intégration externe (résilience, leçon de la panne Microsoft 365 des 12-13/11/2026) : quand un
  # service est en PANNE D'INFRASTRUCTURE (délai dépassé, connexion refusée, erreur TLS ou réseau), les appels suivants
  # ne le tentent plus pendant `cooldown` secondes et prennent aussitôt le mode dégradé. Sans lui, chaque requête d'un
  # kiosque attendrait le délai complet du service en panne, occuperait un fil du serveur et ferait tomber le reste.
  #
  # Garde-fous (revue sécurité MEDIUM-1 de 2a6bf76) :
  # - seules les erreurs de `trip_on` comptent : un identifiant invalide, une entrée refusée ou une réponse incomplète
  #   donnent le mode dégradé (`errors`) sans jamais ouvrir le circuit — un inconnu ne peut pas le provoquer ;
  # - ouverture au SEUIL de `threshold` pannes en `window` secondes, jamais à la première ;
  # - demi-ouverture : passé `cooldown`, UN SEUL appel sonde le service (les autres restent en mode dégradé) ; succès →
  #   fermé, échec d'infrastructure → rouvert ;
  # - la clé nomme le service ET sa portée (entité, annuaire) : la panne d'un annuaire n'en coupe jamais un autre.
  #
  # État en mémoire du processus (jamais en base ni dans le cache partagé : le coupe-circuit doit marcher même si
  # ceux-ci peinent). Aucune donnée personnelle : la clé porte des noms d'adaptateur, d'hôte ou d'entité publique.
  module CircuitBreaker
    DEFAULT_COOLDOWN = 30 # secondes
    DEFAULT_THRESHOLD = 3
    DEFAULT_WINDOW = 30 # secondes

    State = Struct.new(:failures, :open_until, :probing)

    @mutex = Mutex.new
    @states = {}

    module_function

    # Exécute le bloc si le circuit le permet. Circuit ouvert, ou erreur de `errors` (dont `trip_on`, qui compte pour
    # l'ouverture) : le bloc `fallback` est appelé à la place (l'erreur est relevée s'il n'y en a pas). Une erreur du
    # repli remonte telle quelle, sans second essai.
    def call(key, errors:, trip_on: errors, threshold: DEFAULT_THRESHOLD, window: DEFAULT_WINDOW, cooldown: DEFAULT_COOLDOWN,
             fallback: nil)
      key = key.to_s
      case admit(key)
      when :open
        raise errors.first, "circuit ouvert (#{key})" unless fallback

        return fallback.call(:open)
      when :probe
        probing = true
      end

      begin
        result = yield
      rescue *errors => e
        if trip_on.any? { |klass| e.is_a?(klass) }
          failure!(key, e, threshold: threshold, window: window, cooldown: cooldown, probing: probing)
        elsif probing
          release_probe!(key)
        end
        raise unless fallback

        failed = true
      rescue StandardError
        release_probe!(key) if probing
        raise
      end
      return fallback.call(:failed) if failed

      close!(key)
      result
    end

    # :closed (appel normal), :probe (cet appel sonde un circuit à demi ouvert) ou :open.
    def admit(key)
      @mutex.synchronize do
        state = @states[key]
        next :closed if state.nil? || state.open_until.nil?
        next :open if monotonic < state.open_until || state.probing

        state.probing = true
        :probe
      end
    end

    def open?(key)
      @mutex.synchronize do
        state = @states[key.to_s]
        !state.nil? && !state.open_until.nil? && (monotonic < state.open_until || state.probing)
      end
    end

    def failure!(key, error, threshold:, window:, cooldown:, probing: false)
      opened = @mutex.synchronize do
        state = (@states[key] ||= State.new([], nil, false))
        now = monotonic
        state.failures = state.failures.select { |at| at > now - window } << now
        if probing || state.failures.size >= threshold
          state.open_until = now + cooldown
          state.probing = false
          true
        end
      end
      Rails.logger.warn({ event: "circuit.open", key: key, error: error.class.name, cooldown_s: cooldown }.to_json) if opened
    end

    def release_probe!(key)
      @mutex.synchronize { @states[key]&.probing = false }
    end

    def close!(key)
      @mutex.synchronize { @states.delete(key.to_s) }
    end

    # Circuits ouverts DANS CE PROCESSUS, comptés par domaine (« directory », « messaging ») : jamais la clé entière, qui
    # porte un hôte et un identifiant public d'entité (sonde /up/jobs, sans donnée d'entité).
    def open_counts
      keys = @mutex.synchronize { @states.keys }
      keys.select { |key| open?(key) }.group_by { |key| key.split(":").first }.transform_values(&:size)
    end

    # Pour les tests.
    def reset!
      @mutex.synchronize { @states.clear }
    end

    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
