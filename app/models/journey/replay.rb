# frozen_string_literal: true

module Journey
  # Le serveur rejoue le chemin d'un visiteur sur le parcours servi (Journey::Published) avec ses réponses et les faits
  # qu'il calcule (Journey::Facts) : c'est ce chemin, et lui seul, qui dit quelles étapes sont exigées à l'arrivée
  # (garde anti-saut : règlement, tâches, consignes, photo). Remplace VisitorType#screen? et #skipped_screens (E4).
  class Replay
    attr_reader :source, :nodes, :due_kinds, :facts, :no_dispense

    # visitor : visiteur reconnu avec certitude (jeton, ou nom + e-mail), sinon nil. answers : FormAnswers#custom.
    # invitation : le visiteur est reconnu par un jeton d'INVITATION émis par le serveur (QrToken origin « invitation »).
    # Depuis le téléphone (KIO-14), c'est la seule preuve qui dispense (documents dus compris) ; nom ou e-mail tapés,
    # jeton « name_search » ou jeton sans origine : aucune dispense. « Déjà venu » reste faux. À la tablette, rien ne
    # change (décision Axionyx 02/12 22h00 point 1, précisée à 22h19 et 22h28).
    # returning : le serveur a vérifié un jeton « returning » du lot A pour CE visiteur (Facts.returning_visitor) ; seule
    # preuve du fait « déjà venu », jamais depuis le téléphone.
    def initialize(visitor_type, site_tenant:, visitor: nil, answers: {}, announced: false, source: nil, invitation: false, returning: false)
      @source = source || Published.for(visitor_type, site_tenant: site_tenant)
      @no_dispense = Current.kiosk_remote.present? && !invitation
      # Documents dus du TYPE seulement (ceux de ses étapes « règlement ») : un type sans document à signer n'en exige pas.
      type_kinds = Replay.path_policy_kinds(@source.document["nodes"].select { |node| node["kind"] == "step" }, [])
      @due_kinds = Facts.due_kinds(site_tenant, visitor, remote: @no_dispense).select { |kind| type_kinds.nil? || type_kinds.include?(kind) }
      # « Déjà venu » : jeton « returning » vérifié par le serveur, à la tablette seulement ; jamais le bouton de la tablette.
      @facts = Facts.for(due_kinds: @due_kinds, announced: announced, returning: returning == true && visitor.present? && Current.kiosk_remote.blank?)
      @nodes = Path.nodes_for(@source.document, "answers" => answers.to_h, "facts" => @facts)
    end

    def steps = @steps ||= nodes.map { |node| node["step"] }

    def step?(step) = steps.include?(step.to_s)

    # Étapes du parcours que ce chemin évite, parmi celles qu'une règle pouvait sauter (même sens et mêmes valeurs que
    # check_ins.skipped_screens et le journal, VisitorType::RULE_SCREENS).
    def skipped = (source.steps - steps) & VisitorType::RULE_SCREENS

    def version = source.version

    # Faits que la tablette reçoit pour jouer le même chemin (booléens seulement, ni nom ni identifiant).
    def kiosk_facts = { returning: facts["returning"], policy_due: facts["policy_due"] }

    # Règlements que la tablette fait signer, et exactement ceux que l'arrivée exige et enregistre : en attente pour
    # `dispense` (visiteur reconnu, sinon nil : tous), limités aux genres du chemin (path_policy_kinds).
    def policies_to_sign(site_tenant, dispense)
      return [] unless step?(:policy)

      kinds = path_policy_kinds
      PolicySigning.pending(site_tenant, dispense, remote: no_dispense).select { |policy| kinds.nil? || kinds.include?(policy.kind) }
    end

    # Genres de règlement à faire signer : nil = tous ceux en attente ; sinon la liste (vide : rien). Les documents des
    # étapes « règlement » du chemin (sans réglage « documents » : tous), plus les documents DUS quel que soit le dessin.
    def path_policy_kinds = Replay.path_policy_kinds(nodes, due_kinds)

    def self.path_policy_kinds(nodes, due_kinds)
      policies = nodes.select { |node| node["step"] == "policy" }
      return nil if policies.any? { |node| !node.dig("settings", "documents").is_a?(Array) }

      (policies.flat_map { |node| node.dig("settings", "documents") } + due_kinds).uniq
    end
  end
end
