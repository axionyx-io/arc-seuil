# frozen_string_literal: true

require "base64"
require "yaml"

module Seuil
  module Seeds
    # Annuaire OpenLDAP de l'instance de présentation, tiré du fichier du jeu (db/seeds/showcase_directory.yml) : mêmes
    # personnes, mêmes groupes, comptes désactivés en `employeeType: disabled` (lu par Directory::Ldap).
    # Depuis le 28/11 : l'annuaire de la démo était écrit à la main hors du dépôt ; un compte ajouté au jeu (l'ancien
    # collaborateur d'INT-01) n'y arrivait jamais. Aucun mot de passe ici : `__USER_PASSWORD__` (remplacé par
    # docker/openldap/entrypoint.sh) ou, pour un annuaire déjà en place, la ligne `userPassword` de son fichier reprise
    # telle quelle (`keep_from`), sans jamais être affichée. Sortie : `bin/rails seuil:showcase_ldif[ancien.ldif] > nouveau.ldif`.
    module ShowcaseLdif
      SUFFIX = "dc=acme,dc=example"
      SERVICE_DN = "cn=seuil,ou=services,#{SUFFIX}".freeze

      module_function

      def call(directory: Showcase::DIRECTORY, keep_from: nil)
        data = YAML.safe_load_file(directory)
        kept = keep_from ? passwords(File.read(keep_from)) : {}
        blocks = [ base_entries(data, kept) ]
        data.fetch("users").each { |user| blocks << person(user, kept) }
        data.fetch("groups").each { |group| blocks << group(group, data.fetch("users")) }
        "#{blocks.join("\n\n")}\n"
      end

      def dn_of(login) = "uid=#{login},ou=people,#{SUFFIX}"

      # Valeur hors ASCII (accents) en base64 (« attribut:: », RFC 2849), comme l'annuaire écrit à la main.
      def attr(name, value)
        value = value.to_s
        value.ascii_only? && !value.start_with?(" ", ":", "<") ? "#{name}: #{value}" : "#{name}:: #{Base64.strict_encode64(value)}"
      end

      # dn → ligne userPassword d'un annuaire existant (hachage gardé tel quel).
      def passwords(ldif)
        ldif.split(/\n\s*\n/).each_with_object({}) do |block, out|
          dn = block[/^dn: (.+)$/, 1]
          line = block[/^userPassword:.*$/]
          out[dn] = line if dn && line
        end
      end

      def base_entries(data, kept)
        ous = data.fetch("groups").map { |g| g["dn"].split(",")[1].delete_prefix("ou=") }.uniq
        entries = [ "dn: #{SUFFIX}\nobjectClass: top\nobjectClass: dcObject\nobjectClass: organization\ndc: acme\no: Instance de demonstration",
                    "dn: ou=people,#{SUFFIX}\nobjectClass: organizationalUnit\nou: people" ]
        ous.each { |ou| entries << "dn: ou=#{ou},#{SUFFIX}\nobjectClass: organizationalUnit\nou: #{ou}" }
        entries << "dn: ou=services,#{SUFFIX}\nobjectClass: organizationalUnit\nou: services"
        entries << "dn: #{SERVICE_DN}\nobjectClass: applicationProcess\nobjectClass: simpleSecurityObject\ncn: seuil\n" \
                   "#{kept[SERVICE_DN] || 'userPassword: __SERVICE_PASSWORD__'}"
        entries.join("\n\n")
      end

      def person(user, kept)
        dn = dn_of(user.fetch("login"))
        given, *rest = user.fetch("name").split
        lines = [ "dn: #{dn}", "objectClass: inetOrgPerson", "objectClass: organizationalPerson", "objectClass: person",
                  "uid: #{user['login']}", attr("cn", user["name"]), attr("sn", rest.join(" ").presence || given), attr("givenName", given),
                  attr("displayName", user["name"]), attr("mail", user["email"]) ]
        lines << attr("ou", user["department"]) if user["department"]
        lines << "employeeType: #{user['disabled'] ? 'disabled' : 'active'}"
        lines << attr("telephoneNumber", user["phone"]) if user["phone"]
        lines << "manager: #{dn_of(user['manager'])}" if user["manager"]
        lines << (kept[dn] || "userPassword: __USER_PASSWORD__")
        lines.join("\n")
      end

      def group(group, users)
        cn = group.fetch("dn")[/\Acn=([^,]+)/, 1]
        members = users.select { |u| Array(u["groups"]).include?(group["dn"]) }.map { |u| "member: #{dn_of(u['login'])}" }
        [ "dn: #{group['dn']}", "objectClass: groupOfNames", "cn: #{cn}", "description: role #{group['role']} pour #{group['tenant']}", *members ].join("\n")
      end
    end
  end
end
