# frozen_string_literal: true

require "yaml"

module Seuil
  module Adapters
    module Directory
      # Annuaire en mémoire alimenté par un fichier YAML (db/seeds/directory.yml par défaut) : sert
      # au développement, aux tests et à la démonstration, sans aucun serveur LDAP.
      class Fake < Base
        attr_reader :people

        def initialize(path: Seuil.config[:fake_directory], people: nil)
          super()
          @passwords = {}
          @people = people || load(Rails.root.join(path))
        end

        def authenticate(login, password)
          person = find_user(login)
          return nil if person.nil? || password.blank?
          raise AccountDisabled, person.login unless person.active

          @passwords[person.login] == password ? person : nil
        end

        def find_user(login)
          people[login.to_s.strip.downcase]
        end

        def search_users(query, limit: 10)
          needle = query.to_s.strip.downcase
          return [] if needle.length < 3

          people.values.select(&:active).select { |p| p.login.include?(needle) || p.name.downcase.include?(needle) }.first(limit)
        end

        def each_user(&)
          people.values.each(&)
        end

        def healthy?
          true
        end

        private

        def load(path)
          data = YAML.safe_load_file(path)
          data.fetch("users").to_h do |u|
            person = Person.new(guid: u["guid"], login: u["login"], name: u["name"], email: u["email"], department: u["department"],
                                phone: u["phone"], manager_login: u["manager"], groups: u.fetch("groups", []), active: !u["disabled"])
            @passwords[person.login] = u["password"]
            [ person.login, person ]
          end
        end
      end
    end
  end
end
