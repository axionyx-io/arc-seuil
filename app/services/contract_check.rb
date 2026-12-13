# frozen_string_literal: true

require "digest"

# Contrôle d'un contrat d'interface supposé contre un système RÉEL (INT-02 Exos, INT-04 UniFi, INT-12 SMS ; plan du lot 4, vague 0).
# Rejoue le cycle de vie complet par le connecteur de production (mêmes chemins et champs, config/*_contract.yml) et
# rend un rapport étape par étape. Seul un rapport entièrement vert, obtenu contre un système qui n'est pas le
# simulateur fourni, permet de passer le contrat à `verified: true` (`bin/contract-check <domaine> --confirm`) : un
# simulateur qui lit ce même fichier ne prouverait rien. Le rapport ne porte ni secret ni donnée personnelle : hôte du
# système, empreinte du contrat contrôlé, étapes, classe et message d'erreur.
class ContractCheck
  Step = Data.define(:name, :status, :detail) do
    def ok? = status == "ok"
  end

  class Report
    attr_reader :domain, :host, :contract_sha256, :steps, :checked_at

    def initialize(domain:, host:, contract_sha256:, simulated:, steps:, checked_at:, leftover:)
      @domain = domain
      @host = host
      @contract_sha256 = contract_sha256
      @simulated = simulated
      @steps = steps
      @checked_at = checked_at
      @leftover = leftover
    end

    def simulated? = @simulated
    def ok? = steps.all?(&:ok?)

    def to_markdown
      lines = [ "# Contrôle du contrat #{domain} — #{checked_at.utc.iso8601}", "",
                "- Système contrôlé : `#{host}`#{simulated? ? ' (SIMULATEUR : ne vaut pas confirmation)' : ''}",
                "- Contrat contrôlé : `#{DOMAINS.fetch(domain)[:path].call.relative_path_from(Rails.root)}`, SHA-256 `#{contract_sha256}`",
                "- Résultat : **#{ok? ? 'CONCORDANT' : 'NON CONCORDANT'}**", "", "| Étape | Résultat | Détail |", "|---|---|---|" ]
      steps.each { |s| lines << "| #{s.name} | #{s.status} | #{s.detail.to_s.tr('|', '/')} |" }
      lines << "" << "Reste sur le système :" if @leftover.any?
      @leftover.each { |item| lines << "- #{item}" }
      lines.join("\n") + "\n"
    end
  end

  class Refused < StandardError; end

  # Chaque domaine : l'adaptateur réel, son contrat, et le cycle à rejouer (étapes dépendantes : la première en échec
  # arrête le cycle, les suivantes sont « non jouée »).
  DOMAINS = {
    "exos" => {
      path: -> { Seuil::Adapters::AccessControl::Exos::CONTRACT_PATH },
      # Retrait confirmé = retrait accepté ET badge relu inactif (revue v0, LOW) ; sinon le badge est signalé restant.
      revocation: [ "retrait du badge", "lecture du badge retiré" ],
      adapter: -> { Seuil::Adapters.for(:access_control, name: "exos") },
      host: -> { Seuil.config.dig(:exos, :base_url) },
      # Ce qui reste sur le système réel : la personne (le contrat ne prévoit pas sa suppression) et, si le retrait a
      # échoué, un badge qui peut rester ACTIF jusqu'à sa fin (G5 du 13/11, LOW 1).
      leftover: lambda do |ctx, revoked|
        left = []
        left << "la personne de contrôle « Contrôle Contrat Seuil » (aucune suppression de personne dans le contrat) : à retirer à la main dans Exos" if ctx[:person]
        left << "un badge possiblement ACTIF jusqu'à #{ctx[:until].utc.strftime('%H:%M')} UTC (retrait non confirmé) : à retirer à la main dans Exos" if ctx[:badge] && !revoked
        left
      end,
      steps: lambda do |adapter, ctx|
        [
          [ "sonde (health)", -> { adapter.healthy? || raise(Seuil::Adapters::AccessControl::Base::Error, "sonde en échec") } ],
          [ "création de la personne", lambda {
            ctx[:person] = adapter.create_person(first_name: "Contrôle", last_name: "Contrat Seuil", company: "Arc Seuil")
            "identifiant rendu (#{ctx[:person].external_ref.length} caractères)"
          } ],
          [ "émission du badge (15 min)", lambda {
            ctx[:until] = 15.minutes.from_now
            ctx[:badge] = adapter.issue_badge(ctx[:person].external_ref, access_profile: ENV.fetch("EXOS_CHECK_PROFILE", "visitor"),
                                                                     valid_until: ctx[:until])
            ctx[:badge].active? ? "badge actif" : raise(Seuil::Adapters::AccessControl::Base::Error, "badge rendu inactif (champ de statut ?)")
          } ],
          [ "lecture du badge actif", lambda {
            adapter.status(ctx[:badge]).active? ? "actif" : raise(Seuil::Adapters::AccessControl::Base::Error, "lu inactif juste après l'émission")
          } ],
          [ "retrait du badge", lambda {
            adapter.revoke_badge(ctx[:badge]) ? "retiré" : raise(Seuil::Adapters::AccessControl::Base::Error, "retrait refusé (réponse fausse)")
          } ],
          [ "lecture du badge retiré", lambda {
            adapter.status(ctx[:badge]).active? ? raise(Seuil::Adapters::AccessControl::Base::Error, "encore actif après le retrait") : "inactif"
          } ]
        ]
      end
    },
    "unifi" => {
      path: -> { Seuil::Adapters::Wifi::Unifi::CONTRACT_PATH },
      revocation: [ "suppression du bon", "suppression d'un bon déjà supprimé" ],
      adapter: -> { Seuil::Adapters.for(:wifi, name: "unifi") },
      host: -> { Seuil.config.dig(:unifi, :base_url) },
      leftover: lambda do |ctx, revoked|
        ctx[:cred] && !revoked ? [ "un bon d'accès valable jusqu'à #{ctx[:until].utc.strftime('%H:%M')} UTC (suppression non confirmée) : à supprimer à la main sur la console" ] : []
      end,
      steps: lambda do |adapter, ctx|
        [
          [ "sonde (site)", -> { adapter.healthy? || raise(Seuil::Adapters::Wifi::Base::Error, "sonde en échec") } ],
          [ "création d'un bon (15 min)", lambda {
            ctx[:until] = 15.minutes.from_now
            ctx[:cred] = adapter.create_guest(label: "seuil-contract-check", valid_from: Time.current, valid_until: ctx[:until])
            "bon rendu (code de #{ctx[:cred].password.length} caractères)"
          } ],
          [ "suppression du bon", -> { adapter.revoke_guest(ctx[:cred].external_id) ? "supprimé" : raise(Seuil::Adapters::Wifi::Base::Error, "suppression refusée") } ],
          [ "suppression d'un bon déjà supprimé", lambda {
            adapter.revoke_guest(ctx[:cred].external_id) ? raise(Seuil::Adapters::Wifi::Base::Error, "le bon existe encore") : "refusée, comme attendu"
          } ]
        ]
      end
    },
    # Passerelle SMS (INT-12, Q6) : un SMS de contrôle vers SMS_CHECK_TO (numéro de l'équipe qui fait le contrôle),
    # puis la relecture de son statut par le chemin de suivi de remise.
    "sms" => {
      path: -> { Seuil::Adapters::Sms::Gateway::CONTRACT_PATH },
      revocation: nil,
      adapter: -> { Seuil::Adapters.for(:sms, name: "gateway") },
      host: -> { Seuil.config.dig(:sms_gateway, :base_url) },
      leftover: ->(_ctx, _revoked) { [] },
      steps: lambda do |adapter, ctx|
        [
          [ "sonde (compte)", -> { adapter.healthy? ? "ok" : raise(Seuil::Adapters::Sms::Base::Error, "sonde en échec") } ],
          [ "envoi d'un SMS de contrôle", lambda {
            to = ENV["SMS_CHECK_TO"].presence || raise(Seuil::Adapters::Sms::Base::Error, "SMS_CHECK_TO non défini")
            ctx[:ref] = adapter.send_sms(to: to, body: "Arc Seuil : contrôle du contrat SMS.")
            %w[queued sent delivered].include?(ctx[:ref].status) ? "accepté (#{ctx[:ref].status})" : raise(Seuil::Adapters::Sms::Base::Error, "statut #{ctx[:ref].status}")
          } ],
          [ "lecture du statut de remise", lambda {
            status = adapter.status(ctx[:ref]).status
            status == "unknown" || status == "failed" ? raise(Seuil::Adapters::Sms::Base::Error, "statut relu : #{status}") : status
          } ]
        ]
      end
    }
  }.freeze

  def self.run(domain, adapter: nil, base_url: nil, clock: Time)
    spec = DOMAINS.fetch(domain.to_s) { raise ArgumentError, "domaine inconnu : #{domain} (#{DOMAINS.keys.join(', ')})" }
    adapter ||= spec[:adapter].call
    ctx = {}
    failed = false
    steps = spec[:steps].call(adapter, ctx).map do |name, action|
      next Step.new(name: name, status: "non jouée", detail: "étape précédente en échec") if failed

      Step.new(name: name, status: "ok", detail: action.call.to_s.presence || "ok")
    rescue StandardError => e # KeyError (champ absent), Error, Unavailable : tout est rapporté, rien n'est caché
      failed = true
      Step.new(name: name, status: "ÉCHEC", detail: "#{e.class.name.demodulize} : #{e.message.truncate(160)}")
    end
    host = URI((base_url || spec[:host].call).to_s).host.presence || "?"
    revoked = Array(spec[:revocation]).all? { |name| steps.any? { |step| step.name == name && step.ok? } }
    Report.new(domain: domain.to_s, host: host,
               contract_sha256: Digest::SHA256.file(spec[:path].call).hexdigest, simulated: adapter.simulated?,
               steps: steps, checked_at: clock.current, leftover: spec[:leftover].call(ctx, revoked))
  end

  # Passe le contrat à `verified: true` : seulement sur un rapport concordant, contre un système réel, et si le contrat
  # n'a pas changé depuis le contrôle (même empreinte). La ligne garde la trace du contrôle.
  def self.confirm!(report, path: DOMAINS.fetch(report.domain)[:path].call)
    raise Refused, "contrôle non concordant : contrat non confirmé" unless report.ok?
    raise Refused, "contrôle fait contre le simulateur : il ne confirme rien" if report.simulated?
    raise Refused, "le contrat a changé depuis le contrôle : relancer le contrôle" unless Digest::SHA256.file(path).hexdigest == report.contract_sha256

    text = File.read(path)
    raise Refused, "ligne « verified: false » introuvable dans #{File.basename(path)}" unless text.match?(/^verified: false\b.*$/)

    File.write(path, text.sub(/^verified: false\b.*$/,
                              "verified: true  # confirmé le #{report.checked_at.utc.to_date.iso8601} par bin/contract-check " \
                              "contre #{report.host} (contrat #{report.contract_sha256[0, 12]})"))
  end
end
