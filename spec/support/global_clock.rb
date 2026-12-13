# frozen_string_literal: true

# Horloge GLOBALE de la suite (passe ciblée de bin/ci à 23:55 puis 00:05, heure de Zurich ; ordre d'Axionyx du 28/11,
# 20h29). Démonstration testée autour de minuit, deux défauts « dépend de l'heure » le 28/11 : une spec WebKit figeait le
# serveur à midi et pas le navigateur ; le jeu de démonstration refusait une visite de durée 0 le soir.
#
# SEUIL_SPEC_NOW (ISO 8601 avec décalage, ex. 2027-01-05T23:55:00+01:00) posé : chaque exemple COMMENCE à cet instant,
# puis le temps s'écoule normalement (un exemple qui attend qu'une échéance passe la voit passer). Côté serveur : Time.now,
# Time.new sans argument, Date.today et DateTime.now décalés (donc Time.current, Time.zone.now, Date.current). Côté
# navigateur (specs système, Playwright) : Date de chaque page part de l'heure du serveur à sa création.
#
# Un exemple qui pose SA propre heure la garde : travel_to, freeze_time, :midday et :frozen_clock s'appliquent par-dessus
# (Rails remplace ces méthodes et rend, à travel_back, la version décalée ; un travel_to à bloc reste permis, la passe ne
# passe pas par travel_to). Variable absente : rien n'est installé, aucun changement de comportement.
module Seuil
  module SpecClock
    ENV_NAME = "SEUIL_SPEC_NOW"

    class << self
      # Décalage courant (secondes, Rational) ajouté à l'horloge réelle ; 0 hors exemple.
      attr_reader :offset

      def target_from_env(env = ENV)
        value = env[ENV_NAME].to_s.strip
        return nil if value.empty?

        unless value.match?(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2})?(\.\d+)?(Z|[+-]\d{2}:\d{2})\z/)
          raise ArgumentError, "#{ENV_NAME} attend un instant ISO 8601 AVEC décalage (ex. 2027-01-05T23:55:00+01:00), reçu #{value.inspect}"
        end

        Time.iso8601(value)
      end

      def installed? = Time.respond_to?(:__seuil_real_now)

      # Horloge réelle, jamais décalée ni remplacée par travel_to (pour mesurer et pour les specs du mécanisme).
      def real_now = Time.at(0, Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond), :nanosecond)

      # Remplace une fois pour toutes Time.now, Time.new, Date.today et DateTime.now par l'horloge réelle + décalage.
      # Méthodes définies sur la classe singleton (pas un prepend) : les stubs de travel_to les recouvrent et les rendent.
      def install!
        return if installed?

        Time.singleton_class.class_eval do
          alias_method :__seuil_real_now, :now
          alias_method :__seuil_real_new, :new

          def now(**options)
            offset = Seuil::SpecClock.offset
            return __seuil_real_now(**options) if offset.zero?

            Time.at(__seuil_real_now.to_r + offset, **options)
          end

          def new(*args, **options)
            args.empty? ? now(**options) : __seuil_real_new(*args, **options)
          end
        end
        Date.singleton_class.class_eval do
          alias_method :__seuil_real_today, :today
          define_method(:today) { |*args| Seuil::SpecClock.offset.zero? ? __seuil_real_today(*args) : Time.now.to_date }
        end
        DateTime.singleton_class.class_eval do
          alias_method :__seuil_real_now, :now
          define_method(:now) { |*args| Seuil::SpecClock.offset.zero? ? __seuil_real_now(*args) : Time.now.to_datetime }
        end
      end

      # Exécute le bloc avec une horloge qui part de +target+ et avance normalement.
      def starting_at(target)
        install!
        @offset = target.to_r - Time.__seuil_real_now.to_r
        yield
      ensure
        @offset = 0
      end
    end

    @offset = 0
  end
end

SEUIL_SPEC_NOW = Seuil::SpecClock.target_from_env

if SEUIL_SPEC_NOW
  Seuil::SpecClock.install!

  RSpec.configure do |config|
    config.around { |example| Seuil::SpecClock.starting_at(SEUIL_SPEC_NOW) { example.run } }
    config.before(:suite) do
      zurich = SEUIL_SPEC_NOW.in_time_zone("Europe/Zurich")
      puts "Horloge globale : chaque exemple commence au #{zurich.strftime('%d.%m.%Y %H:%M:%S %Z')} (#{Seuil::SpecClock::ENV_NAME})"
    end
  end

  # Page du navigateur créée à l'heure du serveur : Date (new Date(), Date.now(), Date()) décalé du même écart que le
  # serveur, par un script posé au premier chargement ; le temps de la page avance ensuite normalement. Pas de
  # clock.install ici : il remplace aussi performance, setTimeout et requestAnimationFrame (entrées de ressources et de
  # peinture vides : service worker de la borne sans ressources, PERF-02 sans first-contentful-paint, passe du 28/11).
  # Un exemple qui déplace le serveur après l'ouverture de la page appelle browser_clock_at_server_time! (clock.install).
  module Seuil
    module SpecClock
      # Fonction simple, statiques natives recopiées (parse, UTC) : clock.install, posé ensuite par un exemple, prend ce
      # Date pour l'original et recopie ses propriétés propres (une classe dérivée les perdait). Si l'horloge de
      # Playwright est déjà là (posée avant ce script), le script s'efface ; si l'exemple la pose ensuite (install,
      # set_system_time…), le décalage tombe à 0 dans le contexte (ClockYield) : l'horloge de l'exemple fait seule foi.
      DATE_SHIFT_SCRIPT = <<~JS
        (() => {
          if (!/\[native code\]/.test(Function.prototype.toString.call(Date))) return; // horloge de Playwright déjà là
          if (globalThis.__seuilDateOffset === undefined) globalThis.__seuilDateOffset = %<offset>d; // 0 : horloge de l'exemple
          const offset = () => globalThis.__seuilDateOffset || 0;
          const RealDate = Date;
          function ShiftedDate(...args) {
            if (!new.target) return new RealDate(RealDate.now() + offset()).toString();
            return args.length === 0 ? new RealDate(RealDate.now() + offset()) : new RealDate(...args);
          }
          for (const name of Object.getOwnPropertyNames(RealDate)) {
            if (!["length", "name", "prototype"].includes(name)) ShiftedDate[name] = RealDate[name];
          }
          ShiftedDate.prototype = RealDate.prototype;
          ShiftedDate.now = () => RealDate.now() + offset();
          globalThis.Date = ShiftedDate;
        })();
      JS

      def self.shift_page_date(playwright_page)
        offset_ms = ((Time.now.to_r - real_now.to_r) * 1000).round
        playwright_page.add_init_script(script: format(DATE_SHIFT_SCRIPT, offset: offset_ms))
      end

      module ClockYield
        %i[install set_system_time set_fixed_time pause_at].each do |name|
          define_method(name) do |*args, **options|
            unless @seuil_shift_yielded
              @browser_context.add_init_script(script: "globalThis.__seuilDateOffset = 0;")
              @browser_context.pages.each { |page| page.evaluate("() => { globalThis.__seuilDateOffset = 0; }") }
              @seuil_shift_yielded = true
              @browser_context.instance_variable_set(:@seuil_clock_driven, true)
            end
            super(*args, **options)
          end
        end
      end

      # Posé au premier chargement de la page (pas à sa création) : un exemple qui pose l'horloge de Playwright le fait
      # avant sa première visite, et ce script n'est alors jamais posé (les deux ensemble faussaient run_for).
      module PlaywrightPageClock
        def visit(path)
          page = @playwright_page
          if page && !page.instance_variable_get(:@seuil_date_shifted) &&
             !Playwright::PlaywrightApi.unwrap(page.context).instance_variable_get(:@seuil_clock_driven)
            Seuil::SpecClock.shift_page_date(page)
            page.instance_variable_set(:@seuil_date_shifted, true)
          end
          super
        end
      end
    end
  end
  require "capybara/playwright"
  Capybara::Playwright::Browser.prepend(Seuil::SpecClock::PlaywrightPageClock)
  Playwright::ClockImpl.prepend(Seuil::SpecClock::ClockYield)
end
