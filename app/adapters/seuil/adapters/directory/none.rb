# frozen_string_literal: true

module Seuil
  module Adapters
    module Directory
      # Aucun annuaire relié (« none ») : défaut en production quand SEUIL_DIRECTORY_ADAPTER n'est pas réglé (jamais
      # l'annuaire factice et ses mots de passe versionnés). Personne ne s'authentifie par l'annuaire : seuls les comptes
      # de secours locaux (TOTP) se connectent ; aucune recherche d'hôte ; la synchronisation est sautée, jamais une
      # désactivation en masse (CrossTenant::DirectorySync, statut « unlinked »). Affiché « non relié ».
      class None < Base
        def initialize(**)
          super()
        end

        def authenticate(_login, _password) = nil

        def find_user(_login) = nil

        def search_users(_query, limit: 10) = []

        def each_user(&) = nil

        def healthy? = false

        def unlinked? = true
      end
    end
  end
end
