# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-06, KIO-05 (triggers d'ajout seul). Client MySQL Oracle de l'image (essai d'installation en conteneurs du 10/12,
# revue de code 12h13 (f)) : un dump fait exprès (SEUIL_SCHEMA_DUMP=1) écrit « */;; » en fin de ligne pour un trigger sur une
# ligne et « END */;; » pour un corps composé ; db/structure.sql (tenu à la main, écrit par MariaDB à l'origine) les
# écrit sur la ligne suivante. StructureTriggers lit les DEUX formes à l'identique.
RSpec.describe Seuil::StructureTriggers do
  let(:mariadb_form) do
    <<~SQL
      DELIMITER ;;
      /*!50003 CREATE*/ /*!50003 TRIGGER `t_no_delete` BEFORE DELETE ON `t` FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 't is append-only'#{' '}
      */;;
      DELIMITER ;
      DELIMITER ;;
      /*!50003 CREATE*/ /*!50017 DEFINER=`seuil_admin`@`%`*/ /*!50003 TRIGGER `t_update` BEFORE UPDATE ON `t` FOR EACH ROW BEGIN
        IF NEW.a <> OLD.a THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'immutable'; END IF;
      END#{' '}
      */;;
      DELIMITER ;
    SQL
  end
  let(:oracle_form) do
    <<~SQL
      DELIMITER ;;
      /*!50003 CREATE*/ /*!50003 TRIGGER `t_no_delete` BEFORE DELETE ON `t` FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 't is append-only' */;;
      DELIMITER ;
      DELIMITER ;;
      /*!50003 CREATE*/ /*!50017 DEFINER=`seuil_admin`@`%`*/ /*!50003 TRIGGER `t_update` BEFORE UPDATE ON `t` FOR EACH ROW BEGIN
        IF NEW.a <> OLD.a THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'immutable'; END IF;
      END */;;
      DELIMITER ;
    SQL
  end

  it "lit les deux formes (MariaDB et Oracle) en définitions identiques, DEFINER jamais repris" do
    read = ->(sql) { described_class.definitions(sql).map { |d| [ d.name, d.timing, d.table, described_class.normalize(d.body), d.create_sql.include?("DEFINER") ] } }
    expect(read.call(oracle_form)).to eq(read.call(mariadb_form))
    expect(read.call(oracle_form).map(&:first)).to eq(%w[t_no_delete t_update])
    expect(described_class.names(oracle_form)).to eq(%w[t_no_delete t_update])
  end

  it "le fichier du dépôt : chaque trigger cité est lu par le motif (aucun n'y échappe)" do
    expect(described_class.definitions.map(&:name).sort).to eq(described_class.names.sort)
    expect(described_class.names).not_to be_empty
  end
end
