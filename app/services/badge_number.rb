# frozen_string_literal: true

# Numéro de badge saisi par l'accueil (V2-13, Axionyx 02/12 : « si je coche le numéro de badge c'est un simple champ texte et
# c'est l'accueil qui vient juste de [mettre le] numéro … du badge »), en mode « number » du réglage d'entité « Badges »
# (Tenant#badge_mode) : aucun appel ni écran Exos, jamais de BadgeSyncJob. Le numéro est posé sur le passage ouvert
# (check_ins.badge_number, 40 caractères), modifiable tant que le visiteur est présent, journalisé (badge.number_set :
# badge_number et previous_badge_number, jamais de nom ; clés distinctes du « number » de version des lots G et 3). Un même numéro remis à deux personnes présentes du même site est signalé
# (alerte, pas un refus : l'accueil corrige) ; dans l'entité courante seulement (règle 1, aucune lecture inter-entités).
module BadgeNumber
  # Décision d'Axionyx du 03/12 04h05 : au moins un chiffre, 20 caractères au plus, lettres sans accent, chiffres, point
  # et tiret (« 1234 », « A-12 », « B.7 ») ; un nom tapé par erreur (« Marie Curie ») est refusé avant toute écriture.
  MAX_LENGTH = 20
  FORMAT = /\A(?=[^0-9]*[0-9])[A-Za-z0-9.-]+\z/

  class Invalid < StandardError; end

  module_function

  def enabled?(tenant) = tenant&.badge_mode == "number"

  def normalize(value) = value.to_s.unicode_normalize(:nfkc).squish.presence

  # Rend [passage, noms des AUTRES présents du site qui portent le même numéro].
  def set!(check_in, value)
    raise Invalid, "mode" unless enabled?(check_in.tenant)
    raise Invalid, "left" unless check_in.left_at.nil?

    number = normalize(value)
    raise Invalid, "too_long" if number && number.length > MAX_LENGTH
    raise Invalid, "format" if number && !number.match?(FORMAT)

    # Numéro et journal dans UNE transaction (règle 4, geste réel du 02/12) : le journal s'écrit en fin de transaction,
    # sous le verrou de chaîne ; s'il échoue, le numéro n'est pas changé.
    CheckIn.transaction do
      check_in.lock!
      raise Invalid, "left" unless check_in.left_at.nil?

      previous = check_in.badge_number
      if previous != number
        check_in.update!(badge_number: number)
        Seuil::Audit.record("badge.number_set", subject: check_in, after: { "badge_number" => number, "previous_badge_number" => previous })
      end
    end
    [ check_in, duplicates(check_in).map { |other| other.visitor.full_name } ]
  end

  # Autres passages ouverts du même site (entité courante) au même numéro.
  def duplicates(check_in)
    return [] if check_in.badge_number.blank?

    CheckIn.present.where(site_id: check_in.site_id, badge_number: check_in.badge_number).where.not(id: check_in.id)
           .includes(:visitor).order(:arrived_at).to_a
  end

  # Identifiants des passages dont le numéro est porté par au moins deux présents (liste « Sur site »).
  def duplicated_ids(check_ins)
    check_ins.select { |c| c.left_at.nil? && c.badge_number.present? }
             .group_by { |c| [ c.tenant_id, c.site_id, c.badge_number.downcase ] }
             .values.select { |group| group.size > 1 }.flatten.map(&:id).to_set
  end

  # Numéro à rappeler au départ (« badge n° X à récupérer »), seulement en mode « number ».
  def to_return(check_in)
    enabled?(check_in.tenant) ? check_in.badge_number.presence : nil
  end
end
