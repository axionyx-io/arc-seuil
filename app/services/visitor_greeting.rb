# frozen_string_literal: true

# Salutation nominative au kiosque (V2-4, Axionyx 02/12 : « bonjour Madame Exempla ou Monsieur Specimen … pour être sûr que
# c'est la bonne personne »), rendue par le serveur dans chaque langue de l'entité : « Bonjour Madame Exempla » avec une
# civilité, « Bonjour Camille Exempla » sans (jamais devinée d'après le prénom) ; « Au revoir … » au départ. Seulement
# après une identification forte (QR scellé, e-mail exact) ou pour la personne qui vient de taper son nom.
module VisitorGreeting
  module_function

  # { "fr" => { "hello" => "Bonjour Madame Exempla", "goodbye" => "Au revoir Madame Exempla" }, "de" => …, "en" => … }
  # salutation : civilité à employer, par défaut celle de la fiche.
  def for(visitor, locales = Tenant::SUPPORTED_LOCALES, salutation: visitor.salutation)
    Array(locales).map(&:to_s).index_with do |locale|
      name = addressed_name(visitor, locale, salutation)
      { "hello" => I18n.t("kiosk.greeting.hello", name: name, locale: locale),
        "goodbye" => I18n.t("kiosk.greeting.goodbye", name: name, locale: locale) }
    end
  end

  # Salutation d'un PASSAGE (arrivée, départ) : civilité déclarée à la borne ce jour-là (point 2 de la fiche V2, B4,
  # `CheckIn#shown_salutation`), à défaut celle de la fiche ; la fiche, elle, ne change qu'à « Appliquer » à l'accueil
  # (geste 7 de la revue de code du 13/12 : « Madame » saluée après le choix de « Monsieur »).
  def for_check_in(check_in, locales = Tenant::SUPPORTED_LOCALES)
    self.for(check_in.visitor, locales, salutation: check_in.shown_salutation)
  end

  def addressed_name(visitor, locale, salutation = visitor.salutation)
    if Visitor::SALUTATIONS.include?(salutation) && visitor.last_name.present?
      "#{I18n.t("visitors.salutations.#{salutation}", locale: locale)} #{visitor.last_name}"
    else
      visitor.full_name
    end
  end
end
