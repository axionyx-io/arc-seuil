# frozen_string_literal: true

module Seuil
  module Adapters
    module Directory
      # Interface de l'adaptateur annuaire (INT-01, SECU-03). Toutes les implémentations rendent des
      # Seuil::Adapters::Directory::Person et sont vérifiées par le contrat partagé
      # spec/support/shared_examples/directory_adapter.rb.
      class Base
        include Seuil::Adapters::Describable

        class Error < StandardError; end
        class Unavailable < Error; end
        # Panne d'INFRASTRUCTURE (délai dépassé, connexion refusée ou coupée, erreur TLS ou réseau) : seule à compter
        # pour le coupe-circuit. Une réponse refusée ou incomplète reste un simple Unavailable (revue sécurité 2a6bf76).
        class Unreachable < Unavailable; end
        # Le compte existe mais est désactivé dans l'annuaire (userAccountControl / employeeType) : levé
        # avant toute vérification du mot de passe, comme le fait Active Directory (erreur 533), pour que
        # l'écran de connexion puisse dire « Ce compte est désactivé » (recette AD, étape 2).
        class AccountDisabled < Error; end

        # Authentifie un collaborateur ; retourne une Person ou nil (identifiants faux) ; lève AccountDisabled
        # si le compte est désactivé.
        def authenticate(_login, _password)
          raise NotImplementedError
        end

        # Retourne la Person de ce login, ou nil.
        def find_user(_login)
          raise NotImplementedError
        end

        # Recherche par nom ou login (≥ 3 caractères, KIO-04) ; au plus `limit` résultats, actifs seulement.
        def search_users(_query, limit: 10)
          raise NotImplementedError
        end

        # Groupes (DN) dont la personne est membre.
        def groups_of(person)
          person.groups
        end

        # Itère sur toutes les personnes (synchronisation horaire, INT-01).
        def each_user(&)
          raise NotImplementedError
        end

        # Clé du coupe-circuit de CET annuaire (jamais commune à deux annuaires) ; sans donnée personnelle.
        def circuit_key
          "directory:#{self.class.name.to_s.demodulize.underscore.presence || "custom-#{object_id}"}"
        end

        # L'annuaire répond-il ? (sonde de santé, DISP-06)
        def healthy?
          raise NotImplementedError
        end
      end
    end
  end
end
