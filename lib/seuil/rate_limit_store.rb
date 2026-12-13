# frozen_string_literal: true

module Seuil
  # Magasin des compteurs de Rack::Attack (SECU-08), résilient à une panne de la base du cache (résilience, 14/11/2026).
  #
  # Sans lui, Rack::Attack compte dans Rails.cache (Solid Cache) et :
  # - une base du cache qui casse en pleine requête (connexion perdue, table pleine, lecture seule) lève une erreur que
  #   Solid Cache ne rattrape pas : l'arrivée au kiosque et la connexion au back-office tombent en 500 ;
  # - une base du cache injoignable est avalée par Solid Cache (compteur nul, donc 1 à chaque requête) : la limitation de
  #   débit disparaît sans bruit, et chaque requête attend le délai de connexion.
  #
  # Ici, toute erreur de la base du cache bascule sur des compteurs EN MÉMOIRE DU PROCESSUS : la requête passe, et la
  # limitation reste active (par processus, donc un peu plus large, jamais supprimée). Les pannes d'infrastructure ouvrent
  # le coupe-circuit (Seuil::CircuitBreaker) : passé 3 échecs en 30 s, plus aucune requête n'attend la base du cache.
  #
  # Connexion et codes de double authentification (app/login, app/otp) : AUCUN repli, échec fermé (429) depuis la question
  # de G5 d'Axionyx du 28/11 23h06 (voir degraded). Deux replis pour le reste (revue Axionyx de 3b7fac9, MEDIUM) :
  # - connexion unique (app/sso) : AuthCounters, à part, jamais évincé par les autres clés (dont
  #   certaines viennent du client) ; plein, il REFUSE (429) une nouvelle clé au lieu d'en oublier une : la limite par
  #   compte, la seule qui existe (aucun verrouillage en base principale), tient pendant toute la panne ;
  # - tout le reste (kiosque, API, liens) : MemoryStore borné qui évince les plus anciennes ; jamais de refus, jamais une
  #   arrivée ni la liste d'urgence bloquées.
  # Journal : classe d'erreur ou motif seulement, jamais la clé (elle porte un identifiant de connexion ou une adresse).
  class RateLimitStore
    CIRCUIT = "cache:rate_limit"
    INFRA_ERRORS = [ ActiveRecord::ConnectionNotEstablished, ActiveRecord::ConnectionFailed, ActiveRecord::AdapterTimeout ].freeze
    # Solid Cache rattrape lui-même les erreurs passagères et rend nil : ici on les veut, pour basculer.
    RAISE = ->(exception:, **) { raise exception }
    AUTH_RULES = %r{:app/(?:login|otp|sso)/}

    # Compteurs d'authentification pendant une panne : jamais d'éviction ; échus purgés ; plein → refus. Le nom de la clé
    # est rangé par son empreinte SHA-256 (64 octets) : pour app/login/login il porte le login brut du corps de la
    # requête, compté AVANT toute validation de format ; la borne en nombre de clés borne ainsi aussi la mémoire (revue
    # Axionyx, 07h06), et aucun identifiant n'est gardé en clair.
    class AuthCounters
      FULL = 2**31 # dépasse toute limite : Rack::Attack répond 429
      SWEEP_EVERY = 1.0 # secondes entre deux purges des échus quand la table est pleine

      def initialize(max_entries: 50_000)
        @max_entries = max_entries
        @data = {}
        @mutex = Mutex.new
      end

      def increment(name, amount = 1, expires_in: nil, **)
        @mutex.synchronize do
          key = digest(name)
          entry = live(key)
          next entry[0] += amount if entry
          next full! unless room?

          @data[key] = [ amount, expiry(expires_in) ]
          amount
        end
      end

      # Clé absente et table pleine : FULL, comme increment (une règle qui LIT son compteur d'échecs avant d'agir,
      # Seuil::LoginFailures, refuse donc aussi une nouvelle clé pendant la panne).
      def read(name, **) = @mutex.synchronize { live(digest(name))&.first || (room? ? nil : full!) }

      def write(name, value, expires_in: nil, **)
        @mutex.synchronize do
          key = digest(name)
          unless live(key) || room?
            full!
            next false
          end

          @data[key] = [ value, expiry(expires_in) ]
          true
        end
      end

      def delete(name, **) = @mutex.synchronize { !@data.delete(digest(name)).nil? }
      def clear = @mutex.synchronize { @data.clear }
      def size = @mutex.synchronize { @data.size }

      private

      def digest(name) = Digest::SHA256.hexdigest(name.to_s)

      def live(key)
        entry = @data[key]
        return entry if entry && (entry[1].nil? || entry[1] > Time.now.to_f)

        @data.delete(key)
        nil
      end

      # Plein : purge des échus au plus une fois par seconde (revue 3b7fac9, LOW) ; sinon chaque nouvelle clé parcourrait
      # les 50 000 entrées sous le verrou global pendant une rafale.
      def room?
        return true if @data.size < @max_entries

        now = Time.now.to_f
        return false if @swept_at && now - @swept_at < SWEEP_EVERY

        @swept_at = now
        @data.delete_if { |_, (_, expires_at)| expires_at && expires_at <= now }
        @data.size < @max_entries
      end

      def full!
        Rails.logger.warn({ event: "rate_limit.auth_store_full", max_entries: @max_entries }.to_json)
        FULL
      end

      def expiry(expires_in) = expires_in && (Time.now.to_f + expires_in.to_f)
    end

    def self.build(cache = Rails.cache, **)
      primary = cache.is_a?(SolidCache::Store) ? SolidCache::Store.new(cache.options.merge(error_handler: RAISE)) : cache
      new(primary, **)
    end

    attr_reader :primary, :fallback, :auth_fallback

    def initialize(primary, fallback: ActiveSupport::Cache::MemoryStore.new(size: 16.megabytes), auth_fallback: AuthCounters.new)
      @primary = primary
      @fallback = fallback
      @auth_fallback = auth_fallback
    end

    def increment(name, amount = 1, **options) = guarded(name) { |store| store.increment(name, amount, **options) }
    def read(name, **options) = guarded(name) { |store| store.read(name, **options) }
    def write(name, value, **options) = guarded(name) { |store| store.write(name, value, **options) }
    def delete(name, **options) = guarded(name) { |store| store.delete(name, **options) }

    # Pour les tests et l'exploitation : vide tous les compteurs.
    # Efface les compteurs de Rack::Attack (et eux seuls). Solid Cache : DELETE des entrées au préfixe de Rack::Attack
    # dans l'espace de noms du cache, jamais `clear`, qui ferait un TRUNCATE de tout le cache, refusé au compte
    # applicatif (ADR-0006) puis avalé par le coupe-circuit : seuil:recette:unlock sans argument annonçait « tous les
    # compteurs effacés » sans en effacer un seul (audit de recette du 16/11, LOW). Rend le nombre d'entrées effacées en
    # base (nil pour un autre magasin).
    def clear
      deleted = CircuitBreaker.call(CIRCUIT, errors: [ ActiveRecord::ActiveRecordError ], trip_on: INFRA_ERRORS, fallback: ->(_) { }) do
        unless primary.is_a?(SolidCache::Store)
          primary.clear
          next nil
        end

        prefix = [ primary.options[:namespace], Rack::Attack.cache.prefix ].compact.join(":")
        SolidCache::Entry.where("`key` LIKE ?", "#{SolidCache::Entry.sanitize_sql_like(prefix)}:%").delete_all
      end
      fallback.clear
      auth_fallback.clear
      deleted
    end

    private

    # Deadlock MySQL à la 1re écriture d'une clé (Solid Cache : SELECT … FOR UPDATE sur une ligne absente puis INSERT, par
    # plusieurs fils à la fois ; G5 finale d'Axionyx, 28/11) : rejoué, la ligne existe alors et le verrou de ligne
    # sérialise les incréments. Sans rejeu, l'erreur basculait sur le compteur EN MÉMOIRE, et des essais simultanés
    # échappaient au compteur partagé (8 réservations, 6 acceptées pour une limite de 5).
    DEADLOCK_RETRIES = 5

    def guarded(name, &block)
      CircuitBreaker.call(CIRCUIT, errors: [ ActiveRecord::ActiveRecordError ], trip_on: INFRA_ERRORS,
                                   fallback: ->(why) { degraded(name, why, &block) }) do
        attempts = 0
        begin
          block.call(primary)
        rescue ActiveRecord::Deadlocked
          attempts += 1
          raise if attempts > DEADLOCK_RETRIES

          sleep(0.005 * attempts)
          retry
        end
      end
    end

    # Connexion (mot de passe) et codes de double authentification : échec FERMÉ (question de G5 d'Axionyx, 28/11 23h06).
    # Magasin indisponible (après les rejeux d'un deadlock, panne, coupe-circuit ouvert) : la règle reçoit « plein » et
    # REFUSE l'essai (429, page lisible) ; aucun compteur en mémoire (sous charge, des compteurs neufs par processus
    # contournaient les limites). Les autres règles gardent leur repli : général (kiosque, API, liens, exports, évince ses
    # plus anciennes clés, ne refuse jamais) ; connexion unique (app/sso/*) : AuthCounters (jamais évincé, plein → 429).
    FAIL_CLOSED_RULES = %r{:app/(?:login|otp)/}

    # Magasin de l'échec fermé : tout compteur lu ou incrémenté vaut « plein » ; rien n'est écrit ni effacé.
    module Refusing
      module_function

      def increment(*, **) = AuthCounters::FULL
      def read(*, **) = AuthCounters::FULL
      def write(*, **) = false
      def delete(*, **) = false
    end

    def degraded(name, why)
      if name.to_s.match?(FAIL_CLOSED_RULES)
        Rails.logger.warn({ event: "rate_limit.store_failed", reason: why, store: "refused" }.to_json)
        return yield Refusing
      end

      Rails.logger.warn({ event: "rate_limit.store_failed", reason: why, store: "memory" }.to_json) if why == :failed
      yield name.to_s.match?(AUTH_RULES) ? auth_fallback : fallback
    end
  end
end
