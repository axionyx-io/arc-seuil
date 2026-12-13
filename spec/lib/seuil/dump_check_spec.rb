# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-05 (contre-G5 b13, N1). Liste blanche du vidage restauré : seules les formes produites par
# bin/backup passent ; chaque contournement relevé par la contre-revue est refusé.
RSpec.describe Seuil::DumpCheck do
  let(:dir) { Pathname(Dir.mktmpdir("dump-check")) }
  let(:header) do
    <<~SQL
      -- MySQL dump 10.13  Distrib 8.4.11, for Linux (x86_64)
      --
      /*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
      /*!50503 SET NAMES utf8mb4 */;
      /*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;

      CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_development` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;

      USE `seuil_development`;
      DROP TABLE IF EXISTS `visitors`;
      /*!40101 SET @saved_cs_client     = @@character_set_client */;
      /*!50503 SET character_set_client = utf8mb4 */;
      CREATE TABLE `visitors` (
        `id` bigint NOT NULL AUTO_INCREMENT,
        `last_name` text,
        `code` bigint GENERATED ALWAYS AS ((case when (`id` is null) then `id` end)) STORED,
        `active` tinyint(1) NOT NULL DEFAULT '1',
        PRIMARY KEY (`id`),
        CONSTRAINT `fk_x` FOREIGN KEY (`id`) REFERENCES `sites` (`id`) ON DELETE CASCADE
      ) ENGINE=InnoDB AUTO_INCREMENT=5 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
      /*!40101 SET character_set_client = @saved_cs_client */;
      LOCK TABLES `visitors` WRITE;
      /*!40000 ALTER TABLE `visitors` DISABLE KEYS */;
    SQL
  end
  let(:insert) { "INSERT INTO `visitors` VALUES (1,'O\\'Brien; GRANT ALL ON *.* TO x; \\\\u mysql',NULL,0x0A1F,-1.5e-3),(2,'',NULL,NULL,1);" }
  let(:footer) do
    <<~SQL
      /*!40000 ALTER TABLE `visitors` ENABLE KEYS */;
      UNLOCK TABLES;
      CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_development_queue` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;
      USE `seuil_development_queue`;
      /*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
      -- Dump completed on 2026-10-24  3:00:00
    SQL
  end

  after { FileUtils.rm_rf(dir) }

  def check(sql)
    path = dir.join("dump-#{SecureRandom.hex(3)}.sql")
    File.binwrite(path, sql)
    checker = described_class.new(%w[seuil_development seuil_development_queue])
    [ checker.ok?(path), checker.error ]
  end

  def with_line(line, after: insert) = "#{header}#{after}\n#{line}\n#{footer}"

  it "accepte le vidage produit par bin/backup, données piégées comprises (chaînes échappées)" do
    expect(check("#{header}#{insert}\n#{footer}")).to eq([ true, nil ])
  end

  it "refuse un octet NUL ou de l'UTF-8 invalide (grep le voyait comme binaire et ne filtrait plus rien)" do
    expect(check(with_line("GRANT ALL ON *.* TO x;\0")).first).to be(false)
    expect(check(with_line("-- \xFF\xFE".b)).first).to be(false)
  end

  {
    "commentaire avant le mot-clé" => "/* */GRANT ALL ON *.* TO 'x'@'%';",
    "mot-clé coupé sur deux lignes" => "DROP\nDATABASE `seuil_production`;",
    "instruction après un INSERT valide" => "INSERT INTO `visitors` VALUES (3,'a',NULL,NULL,1);GRANT ALL ON *.* TO x;",
    "ligne qui commence par ;" => ";GRANT ALL ON *.* TO x;",
    "commande du client mysql en milieu de ligne" => "INSERT INTO `visitors` VALUES (4,'a',NULL,NULL,1);\\u mysql",
    "commande du client mysql seule" => "\\. /etc/passwd",
    "nom qualifié vers une autre base" => "INSERT INTO mysql.user VALUES ('x');",
    "nom qualifié entre accents graves" => "INSERT INTO `mysql`.`user` VALUES ('x');",
    "mise à jour directe" => "UPDATE `visitors` SET `last_name` = 'x';",
    "fonction" => "CREATE FUNCTION f() RETURNS int RETURN 1;",
    "trigger venu de l'archive" => "/*!50003 CREATE*/ /*!50003 TRIGGER `t` BEFORE DELETE ON `visitors` FOR EACH ROW SET @a = 1 */;;",
    "événement" => "CREATE EVENT e ON SCHEDULE EVERY 1 DAY DO DROP TABLE `visitors`;",
    "PREPARE / EXECUTE" => "PREPARE s FROM 'GRANT ALL ON *.* TO x';",
    "réglage global" => "/*!40101 SET GLOBAL local_infile = 1 */;",
    "USE d'une autre base, nom attendu en commentaire" => "USE mysql; -- `seuil_development`",
    "USE d'une autre base" => "USE `seuil_production`;",
    "CREATE DATABASE d'une autre base" => "CREATE DATABASE /*!32312 IF NOT EXISTS*/ `seuil_production` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */;",
    "SELECT INTO OUTFILE" => "SELECT * FROM `visitors` INTO OUTFILE '/tmp/x';",
    "DELIMITER" => "DELIMITER ;;",
    "commentaire collé (--x n'est pas un commentaire)" => "--x\nGRANT ALL ON *.* TO x;",
    "chaîne non fermée qui avale la suite" => "INSERT INTO `visitors` VALUES (5,'abc);",
    "liste de colonnes avec une expression" => "INSERT INTO `visitors` (`id`, (SELECT 1)) VALUES (6,1);",
    "liste de colonnes qualifiée" => "INSERT INTO `visitors` (`mysql`.`user`) VALUES (7);",
    "liste de colonnes non fermée" => "INSERT INTO `visitors` (`id` VALUES (8);",
    "liste de colonnes vide" => "INSERT INTO `visitors` () VALUES (9);",
    "commentaire dans la liste de colonnes" => "INSERT INTO `visitors` (`id`/**/) VALUES (10);",
    "colonnes sans espace après la virgule" => "INSERT INTO `visitors` (`id`,`a`) VALUES (11,1);",
    "SET au lieu de VALUES" => "INSERT INTO `visitors` (`id`) SET `id` = 12;"
  }.each do |label, line|
    it "refuse : #{label}" do
      expect(check(with_line(line)).first).to be(false)
    end
  end

  it "refuse une chaîne ouverte dans un corps de CREATE TABLE qui cacherait des instructions derrière un commentaire" do
    body = header.sub("  `last_name` text,", "  `last_name` varchar(10) DEFAULT 'x")
    hidden = "-- ') ; CREATE TRIGGER e BEFORE INSERT ON `visitors` FOR EACH ROW SET @a=1; --"
    expect(check("#{body}#{hidden}\n#{insert}\n#{footer}")).to match([ false, /ligne de table interdite/ ])
    expect(check(header.sub("  `last_name` text,", "  `last_name` varchar(10) DEFAULT 'l''a',") + "#{insert}\n#{footer}"))
      .to eq([ true, nil ])
    mixed = header.sub("  `last_name` text,", "  `last_name` varchar(255) DEFAULT '\"' \"")
    hidden_mixed = '-- ") ENGINE=InnoDB; CREATE TRIGGER e BEFORE INSERT ON `visitors` FOR EACH ROW SET @a=1; -- "'
    expect(check("#{mixed}#{hidden_mixed}\n#{insert}\n#{footer}")).to match([ false, /ligne de table interdite/ ])
    expect(check(header.sub("  `last_name` text,", "  `last_name` varchar(10) DEFAULT '\"`',") + "#{insert}\n#{footer}"))
      .to eq([ true, nil ])
  end

  # Installation (relecture2, 09/12) : mysqldump (MySQL 8.4) vide une table à colonne générée (check_ins,
  # visitor_types…) avec la liste de ses autres colonnes ; toute archive réelle était refusée (« instruction hors du
  # vidage attendu »). Le client de l'image de test est celui de MariaDB, qui n'écrit pas cette forme : la vraie sortie
  # MySQL est la fixture ci-dessus, et script/community/essai la rejoue (étape 4, ligne réelle dans visitor_types).
  # Vraie sortie de mysqldump 8.4.11 (conteneur mysql, options exactes de bin/community-backup) sur visitor_types
  # (colonne générée active_key, une ligne fictive), produite par Axionyx le 09/12 à 23:19Z et versionnée telle quelle.
  it "accepte la vraie sortie de mysqldump 8.4 d'une table à colonne générée (INSERT avec liste de colonnes)" do
    path = Rails.root.join("spec/fixtures/files/mysqldump_8_4_generated_column.sql")
    expect(path.read.lines.grep(/\AINSERT INTO `visitor_types` \(`id`, `tenant_id`, .*`retired_at`\) VALUES \(/).size).to eq(1)
    checker = described_class.new(%w[essai_dump_arcseuil])
    expect([ checker.ok?(path), checker.error ]).to eq([ true, nil ])
  end

  it "accepte l'INSERT avec liste de colonnes que mysqldump écrit pour une table à colonne générée" do
    line = "INSERT INTO `visitors` (`id`, `last_name`, `active`) VALUES (3,'l\\'a; GRANT',1),(4,NULL,0);"
    expect(check("#{header}#{insert}\n#{line}\n#{footer}")).to eq([ true, nil ])
  end

  it "refuse une instruction cachée dans le corps d'un CREATE TABLE et un vidage tronqué" do
    body = header.sub("  `last_name` text,", "  `last_name` text); GRANT ALL ON *.* TO x; CREATE TABLE `z` (`a` int,")
    expect(check("#{body}#{insert}\n#{footer}")).to match([ false, /ligne de table interdite/ ])
    expect(check("#{header}#{insert}\n")).to match([ false, /vidage incomplet/ ])
  end
end
