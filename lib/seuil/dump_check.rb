# frozen_string_literal: true

require "set"
require "strscan"

module Seuil
  # Contrôle d'un vidage SQL avant restauration (DISP-05, contre-G5 b13 N1) : LISTE BLANCHE des seules formes que
  # bin/backup produit (mysqldump --skip-triggers, sans routines ni événements), toute autre ligne refusée. Ruby pur
  # (sans Rails) : appelé par bin/restore (`ruby lib/seuil/dump_check.rb FICHIER BASE BASE_QUEUE`) et par les specs.
  # Ce contrôle est une ceinture : l'import se fait par un compte MySQL limité aux deux bases (bin/restore).
  # - octets NUL et UTF-8 invalide refusés ;
  # - instructions de structure à forme fixe, identifiants simples entre accents graves (jamais qualifiés `base`.`t`) ;
  #   USE et CREATE DATABASE seulement pour les deux bases attendues ;
  # - corps de CREATE TABLE : lignes sans « ; », sans barre oblique inverse ni commentaire, chaînes refermées ;
  # - INSERT INTO `t` [(`a`, …)] VALUES : analysés littéral par littéral (NULL, nombres, 0x…, chaînes échappées), une seule
  #   instruction par ligne, rien après le « ; » final : ni instruction cachée, ni commande du client mysql.
  class DumpCheck
    IDENT = /`[a-z0-9_]+`/
    FIXED = [
      "/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;",
      "/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;",
      "/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;",
      "/*!50503 SET NAMES utf8mb4 */;",
      "/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;",
      "/*!40103 SET TIME_ZONE='+00:00' */;",
      "/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;",
      "/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;",
      "/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;",
      "/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;",
      "/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;",
      "/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;",
      "/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;",
      "/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;",
      "/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;",
      "/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;",
      "/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;",
      "/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;",
      "/*!40101 SET @saved_cs_client     = @@character_set_client */;",
      "/*!50503 SET character_set_client = utf8mb4 */;",
      "/*!40101 SET character_set_client = @saved_cs_client */;",
      "UNLOCK TABLES;"
    ].to_set.freeze
    PATTERNS = [
      /\A--( .*)?\z/, /\A\z/,
      /\ADROP TABLE IF EXISTS #{IDENT};\z/, /\ALOCK TABLES #{IDENT} WRITE;\z/,
      %r{\A/\*!40000 ALTER TABLE #{IDENT} (ENABLE|DISABLE) KEYS \*/;\z}
    ].freeze
    TABLE_END = /\A\) ENGINE=InnoDB( AUTO_INCREMENT=\d+)? DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci( ROW_FORMAT=[A-Z]+)?;\z/
    NUMBER = /-?\d+(\.\d+)?([eE][-+]?\d+)?/
    HEX = /0x[0-9A-Fa-f]*/

    attr_reader :error

    def initialize(databases)
      @databases = databases
      @database_line = /\ACREATE DATABASE \/\*!32312 IF NOT EXISTS\*\/ `(?<db>[a-z0-9_]+)` \/\*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci \*\/ \/\*!80016 DEFAULT ENCRYPTION='N' \*\/;\z/
    end

    # Vrai si le fichier est un vidage conforme ; sinon `error` donne la ligne et la raison (sans son contenu).
    def ok?(path)
      in_table = false
      last = nil
      File.open(path, "rb") do |file|
        file.each_line.with_index(1) do |raw, number|
          line = raw.chomp
          return refuse(number, "octet NUL") if line.include?("\0")
          return refuse(number, "UTF-8 invalide") unless line.force_encoding(Encoding::UTF_8).valid_encoding?

          last = line
          if in_table
            next in_table = false if TABLE_END.match?(line)
            return refuse(number, "ligne de table interdite") unless table_body?(line)

            next
          end
          next if FIXED.include?(line) || PATTERNS.any? { |p| p.match?(line) }
          next in_table = true if line.match?(/\ACREATE TABLE #{IDENT} \(\z/)
          next if database?(line)
          next if line.start_with?("INSERT INTO ") && insert?(line)

          return refuse(number, "instruction hors du vidage attendu")
        end
      end
      return refuse(0, "CREATE TABLE non terminé") if in_table
      return refuse(0, "vidage incomplet") unless last.to_s.start_with?("-- Dump completed")

      true
    end

    private

    def refuse(number, reason)
      @error = number.zero? ? reason : "ligne #{number} : #{reason}"
      false
    end

    # Ligne de colonne ou de clé : ni « ; », ni barre oblique inverse, ni commentaire, et la ligne se termine HORS de
    # toute chaîne ou identifiant, état suivi caractère par caractère comme le client mysql ('…', "…", `…` ; '' et ""
    # referment puis rouvrent) : sinon l'analyseur sortirait de la table alors que le serveur serait encore dans une
    # chaîne, y compris avec des guillemets de types mêlés.
    def table_body?(line)
      line.start_with?("  ") && !line.match?(%r{[;\\]|/\*|\*/|--|#}) && quotes_closed?(line)
    end

    def quotes_closed?(line)
      open = nil
      line.each_char do |char|
        next unless [ "'", '"', "`" ].include?(char)

        if open.nil? then open = char
        elsif open == char then open = nil
        end
      end
      open.nil?
    end

    def database?(line)
      use = line.match(/\AUSE `([a-z0-9_]+)`;\z/)
      return @databases.include?(use[1]) if use

      create = line.match(@database_line)
      create ? @databases.include?(create[:db]) : false
    end

    # INSERT INTO `t` VALUES (v,…),(v,…); — chaque valeur est un littéral ; rien d'autre sur la ligne. Une table à
    # colonne générée est vidée avec la liste de ses autres colonnes, « INSERT INTO `t` (`a`, `b`) VALUES … »
    # (installation d'essai du 09/12) : liste d'identifiants simples seulement, rien d'autre ne s'ouvre.
    def insert?(line)
      scanner = StringScanner.new(line)
      return false unless scanner.scan(/INSERT INTO #{IDENT} (?:\(#{IDENT}(?:, #{IDENT})*\) )?VALUES /)

      loop do
        return false unless scanner.scan(/\(/)
        loop do
          return false unless value(scanner)
          break if scanner.scan(/\)/)
          return false unless scanner.scan(/,/)
        end
        return scanner.eos? if scanner.scan(/;/)
        return false unless scanner.scan(/,/)
      end
    end

    def value(scanner)
      return true if scanner.scan(/NULL/) || scanner.scan(HEX) || scanner.scan(NUMBER)
      return false unless scanner.scan(/'/)

      # Chaîne mysqldump : caractères ordinaires, échappements \x ; se termine au premier ' non échappé.
      loop do
        scanner.scan(/[^'\\]+/)
        return true if scanner.scan(/'/)
        return false unless scanner.scan(/\\./m)
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  path, *databases = ARGV
  check = Seuil::DumpCheck.new(databases)
  if check.ok?(path)
    puts "vidage conforme"
  else
    warn "SQL refusé (#{check.error})"
    exit 1
  end
end
