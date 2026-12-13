# frozen_string_literal: true

module Seuil
  module Adapters
    module Directory
      # Personne telle que la restitue l'annuaire (objet de valeur, indépendant d'Active Record).
      Person = Data.define(:guid, :login, :name, :email, :department, :phone, :manager_login, :groups, :active) do
        def initialize(guid:, login:, name:, email: nil, department: nil, phone: nil, manager_login: nil, groups: [], active: true)
          super(guid: guid, login: login.to_s.downcase, name: name, email: email, department: department, phone: phone,
                manager_login: manager_login, groups: Array(groups).map(&:downcase), active: active)
        end

        def member_of?(dn)
          groups.include?(dn.to_s.downcase)
        end
      end
    end
  end
end
