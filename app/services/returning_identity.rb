# frozen_string_literal: true

# « Je suis déjà venu·e » (V2-2) : ce que la fiche désignée par le jeton « returning » prête à la saisie de la tablette.
# Règle tranchée par Axionyx le 07/12 15h54 (revue p14-a, décision du 02/12 23h18), correction du lot A portée par E6 :
# 1. la fiche ne complète QUE les champs standard laissés vides, pour la validation de la saisie ; le numéro de la visite
#    est celui tapé, marqué « saisi à la borne » ; la borne n'écrit JAMAIS la fiche (point 2 de la fiche V2) ;
# 2. si un nom ou un e-mail tapés ne reconnaissent pas la même fiche (correspondance forte, Visitor.match_strong), le jeton
#    est RETIRÉ : il ne prête ni identité, ni « déjà venu », ni signature, ni consignes vues. Sinon une personne qui
#    reprend le lien d'une autre entrerait sous son identité, et la liste d'évacuation serait fausse.
# 3. e6-r1 : un PRÉNOM tapé différent de celui de la fiche (à la casse et aux accents près) se
#    traite comme le nom : jeton retiré, le passage porte ce qui a été tapé, rien n'est pris ni écrit sur la fiche.
#    Jamais un passage au prénom de quelqu'un d'autre.
# Le refus est journalisé (kiosk.qr_rejected, motif « identity_mismatch ») UNE fois, avec l'arrivée enregistrée
# (KioskArrival, dans sa transaction ; E-2 du geste du 07/12 : une tentative refusée puis reprise l'écrivait deux fois) :
# les écrans qui précèdent (règlements, consignes, contrôle de présence) rejouent la même règle sans écrire.
module ReturningIdentity
  # Champs que la fiche prête à la VALIDATION de la saisie (un champ obligatoire laissé vide est satisfait par la fiche
  # gardée), numéro compris depuis le point 2 de la fiche V2 : il est masqué à l'écran et ne se ressaisit que pour le
  # changer. Le numéro de la VISITE reste celui tapé (KioskArrival lit la saisie brute, décision de 23h18).
  FILLABLE_KEYS = FormField::STANDARD_KEYS.dup.freeze

  module_function

  # Point 2 de la fiche V2 (B3) : la fiche montrée est pré-remplie, l'e-mail masqué reste vide. Jeton GARDÉ si prénom et
  # nom tapés sont ceux de la fiche (normalize_name : casse, accents, écritures non latines) et si l'e-mail n'est pas
  # retapé, ou retapé identique ; sinon retiré (e6-r1). Plus de recherche par correspondance forte ici : elle exige un
  # e-mail et refuserait toute personne qui ne retape pas le sien.
  def mismatch?(visitor, identity)
    first, last, email = identity.values_at("first_name", "last_name", "email")
    return true if first.present? && Visitor.normalize_name(first) != Visitor.normalize_name(visitor.first_name)
    return true if last.present? && Visitor.normalize_name(last) != Visitor.normalize_name(visitor.last_name)

    email.present? && email.to_s.strip.downcase != visitor.email.to_s.strip.downcase
  end

  # La fiche si elle vaut pour cette saisie, sinon nil. N'écrit rien.
  def keep(visitor, identity, site: nil)
    return nil if visitor.nil?

    mismatch?(visitor, identity.to_h.stringify_keys) ? nil : visitor
  end

  # Refus du jeton, journalisé sans nom ni adresse (appelé dans la transaction de l'arrivée).
  def journal_refusal(visitor, site:)
    Seuil::Audit.record("kiosk.qr_rejected", subject: site, tenant: visitor.tenant,
                                             after: { "reason" => "identity_mismatch", "purpose" => "returning" })
  end

  # Saisie complétée par la fiche gardée, pour la validation : seulement les champs laissés vides. Fiche retirée (nil) :
  # elle ne prête RIEN (un champ obligatoire vide est alors une erreur de saisie, jamais la valeur d'un autre).
  def fill(answers, visitor)
    return answers if visitor.nil?

    filled = FILLABLE_KEYS.to_h { |key| [ key, visitor[key] ] }.compact_blank
    answers.merge(filled.reject { |key, _| answers[key].present? })
  end
end
