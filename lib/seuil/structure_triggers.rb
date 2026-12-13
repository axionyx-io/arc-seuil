# frozen_string_literal: true

module Seuil
  # Triggers d'ajout seul tels que les décrit db/structure.sql (code de l'installation, jamais une archive) : sert à les
  # recréer après une restauration (`seuil:restore:triggers`) et à vérifier qu'ils sont exactement ceux du code
  # (`CrossTenant::RestoreVerification`). Corps simples (`SIGNAL …`) et composés (`BEGIN … END`, ADR-0025 B1).
  module StructureTriggers
    # mysqldump écrit chaque trigger entre « DELIMITER ;; » et « */;; » : /*!50003 CREATE*/ /*!50003 TRIGGER … */;; ; un
    # dump fait sur une base créée par un autre compte ajoute /*!50017 DEFINER=…*/ (jamais repris : le trigger est recréé
    # par le compte qui restaure).
    PATTERN = %r{/\*!50003 CREATE\*/ (?:/\*!50017 DEFINER=\S+\*/ )?/\*!50003 (TRIGGER `(\w+)` (BEFORE (?:INSERT|UPDATE|DELETE)) ON `(\w+)` FOR EACH ROW (.*?))\s*\*/;;}m
    Definition = Struct.new(:name, :timing, :table, :body) do
      def create_sql = "CREATE TRIGGER `#{name}` #{timing} ON `#{table}` FOR EACH ROW #{body}"
    end

    module_function

    def definitions(sql = Rails.root.join("db/structure.sql").read)
      sql.scan(PATTERN).map { |_statement, name, timing, table, body| Definition.new(name, timing, table, body.strip) }
    end

    # Noms de tous les triggers cités, pour s'assurer qu'aucun n'échappe au motif ci-dessus.
    def names(sql = Rails.root.join("db/structure.sql").read)
      sql.scan(/TRIGGER `(\w+)`/).flatten.uniq
    end

    # Corps comparable : sans commentaires /* … */ ni différences d'espaces.
    def normalize(body)
      body.to_s.gsub(%r{/\*.*?\*/}m, " ").gsub(/\s+/, " ").strip
    end
  end
end
