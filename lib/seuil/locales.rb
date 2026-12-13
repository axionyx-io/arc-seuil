# frozen_string_literal: true

module Seuil
  # Langues = fichiers de traduction présents (KIO-02 ; audit de recette du 17/11). Un fichier n'est une langue que si
  # son NOM ENTIER est un code de deux lettres (« it.yml ») : jamais « devise.en.yml », « rails.yml » ni « fr-CH.yml ».
  # Même règle côté interface : app/frontend/lib/i18n.ts (localeFromPath). Le français (défaut) d'abord, puis l'ordre
  # alphabétique. Chargé par config/application.rb avant Rails : aucune dépendance.
  module Locales
    CODE = /\A[a-z]{2}\z/
    DEFAULT = "fr"

    module_function

    def from_files(paths)
      codes = paths.map { |path| File.basename(path, ".yml") }.grep(CODE).uniq
      codes.sort_by { |code| [ code == DEFAULT ? 0 : 1, code ] }.map(&:to_sym)
    end
  end
end
