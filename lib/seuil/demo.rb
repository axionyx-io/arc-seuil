# frozen_string_literal: true

module Seuil
  # Mode démonstration : SEUIL_DEMO_MODE=1 est le SEUL cas où un adaptateur factice est
  # permis en production (démonstration de vente : badges, Wi-Fi, SMS simulés). Garde-fous : un bandeau
  # « DÉMONSTRATION — données fictives » sur chaque écran (gabarits app, kiosque, lien visiteur, pages publiques), et
  # un refus si une entité réelle existe : seules les entités fictives des seeds (Acme SA, Globex SA) sont admises, au
  # démarrage et à la création d'une entité.
  module Demo
    # Entités fictives des seeds, reconnues au couple identifiant ET nom exacts (revue de 47497e0 : un slug seul se
    # renomme) : liste FERMÉE, jamais un motif. Acme SA et Globex SA (db/seeds/demo.rb) ; « Votre entreprise » et « Entité
    # partenaire », jeu de présentation (db/seeds/showcase.rb ; voie A d'Axionyx du 16/11 19h50), sous des noms
    # NEUTRES qui ont du sens dans le journal de mise en service (ordre d'Axionyx du 28/11 : le Journal
    # lit « Votre entreprise → nom présenté », jamais le nom technique de l'entité fictive).
    FICTITIOUS = { "acme" => "Acme SA", "globex" => "Globex SA", "demo" => "Votre entreprise", "demo-partenaire" => "Entité partenaire" }.freeze
    FICTITIOUS_SLUGS = FICTITIOUS.keys.freeze
    # Noms d'une démo installée avant le 28/11, admis au couple exact le temps de sa remise à neuf : la garde ne répond
    # jamais 503 à la démo servie pour un nom que le jeu lui a donné. Liste fermée, jamais posée par le jeu.
    FORMER_NAMES = { "demo" => "Démo SA", "demo-partenaire" => "Démo Partenaire SA" }.freeze
    class OnRealTenant < StandardError; end

    module_function

    def enabled?(env = ENV) = env.fetch("SEUIL_DEMO_MODE", "") == "1"

    # Au démarrage : refus si une entité non fictive existe. Base injoignable (tâche sans base, image en
    # construction) : vérification laissée à la création d'une entité, jamais un démarrage bloqué pour cela.
    def guard!(enabled: enabled?)
      return unless enabled

      check!
    rescue ActiveRecord::ConnectionNotEstablished, ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid
      nil # refait à la première requête par Gate (revue Axionyx de d3804bc, LOW)
    end

    # Contrôle des entités ; vrai une fois abouti (gardé pour le processus).
    def check!
      real = Tenant.pluck(:slug, :name).reject { |slug, name| fictitious?(slug, name) }.first(3).map(&:first)
      if real.any?
        raise OnRealTenant, "SEUIL_DEMO_MODE=1 refusé : entités réelles présentes (#{real.join(', ')}) ; le mode " \
                            "démonstration n'admet que les entités fictives #{FICTITIOUS_SLUGS.join(', ')}."
      end
      @verified = true
    end

    def verified? = @verified == true

    # Simulations exerçables (Seuil::Adapters.simulation_refused?) : mode démonstration ET entités contrôlées fictives,
    # aussi dans un processus sans requête HTTP (worker Solid Queue, revue sécurité du 27/11, LOW 4).
    def simulations_allowed?
      return false unless enabled?

      verified? || (check! && true)
    rescue StandardError
      false
    end

    def reset! = (@verified = nil)

    # Boîte de réception INTERNE de la démonstration (L4 de la G5) : vrai seulement si le réglage
    # RÉEL d'Action Mailer garde tout e-mail sur place (livraison :test ou :file, ou SMTP vers un hôte de
    # SEUIL_DEMO_MAILBOX_HOSTS, « mailpit » par défaut). Un relais SMTP réel n'est jamais dit « boîte de démonstration ».
    def internal_mailbox?(mailer = ActionMailer::Base)
      method = mailer.delivery_method
      return true if %i[test file].include?(method)

      method == :smtp && mailbox_hosts.include?(mailer.smtp_settings.to_h.symbolize_keys[:address].to_s.strip.downcase)
    end

    def mailbox_hosts(env = ENV) = env.fetch("SEUIL_DEMO_MAILBOX_HOSTS", "mailpit").split(",").map { |h| h.strip.downcase }.reject(&:empty?)

    # Middleware : en mode démonstration, aucune requête n'est servie tant que le contrôle des entités n'a pas abouti
    # (base illisible au démarrage, ou entité réelle présente) ; 503 sans détail. Seul le CONTRÔLE est rattrapé, jamais
    # une erreur de l'application (régression de 63aa8c4, G5 Axionyx du 14/11 12h04 : le rescue de la méthode entière
    # avalait toute erreur ActiveRecord de toute requête, dont l'écriture refusée d'une arrivée en base lecture seule).
    class Gate
      def initialize(app) = @app = app

      def call(env)
        return @app.call(env) unless Demo.enabled? && !Demo.verified?

        begin
          Demo.check!
        rescue OnRealTenant, ActiveRecord::ActiveRecordError => e
          Rails.logger.error({ event: "demo.gate_refused", error: e.class.name }.to_json)
          return [ 503, { "content-type" => "text/plain; charset=utf-8", "cache-control" => "no-store" }, [ "Mode démonstration refusé" ] ]
        end
        @app.call(env)
      end
    end

    # Noms de PRÉSENTATION déclarés par l'exploitant dans le .env de la démo (décisions D1 du 27/11 23h33 et D4 du 28/11
    # 02h03 d'Axionyx) : SEUIL_DEMO_PRESENTED_AS="demo=Client Exemple SA;demo-partenaire=Partenaire Exemple SA", DEUX
    # entrées au plus, identifiants DISTINCTS de la liste fermée, noms de 1 à 120 caractères sans « ; » ni « = ». Chaque
    # couple déclaré est admis EN PLUS du couple d'origine ; toute variable mal formée est ignorée en entier (la garde reste
    # une liste fermée ; les données restent fictives, le bandeau reste affiché).
    PRESENTED_AS = "SEUIL_DEMO_PRESENTED_AS"
    PRESENTED_AS_MAX = 2

    def presented_as(env = ENV)
      entries = env.fetch(PRESENTED_AS, "").split(";", -1).map { |entry| entry.split("=", 2).map(&:to_s) }
      return {} if entries.empty? || entries.size > PRESENTED_AS_MAX
      return {} unless entries.all? { |slug, name| FICTITIOUS.key?(slug) && name.present? && name.length <= 120 && !name.include?("=") }
      return {} unless entries.map(&:first).uniq.size == entries.size

      entries.to_h
    end

    def fictitious?(slug, name)
      [ FICTITIOUS[slug.to_s], FORMER_NAMES[slug.to_s], presented_as[slug.to_s] ].compact.include?(name.to_s)
    end

    # Noms admis, pour le message de refus (28/11) : ceux de cet identifiant s'il est dans la liste
    # fermée (nom neutre, puis nom présenté déclaré), sinon ceux de toutes les entités fictives. Affichage seulement : la
    # règle reste fictitious?, qui admet aussi les anciens noms (FORMER_NAMES) sans les citer : « Démo SA » ne doit
    # plus se lire à l'écran.
    def admitted_names(slug = nil)
      pairs = FICTITIOUS.to_a + presented_as.to_a
      pairs = pairs.select { |key, _| key == slug.to_s } if FICTITIOUS.key?(slug.to_s)
      pairs.map(&:last).uniq
    end
  end
end
