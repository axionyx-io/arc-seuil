-- MySQL dump 10.13  Distrib 8.4.11, for Linux (x86_64)
--
-- Host: localhost    Database: essai_dump_arcseuil
-- ------------------------------------------------------
-- Server version	8.4.11

/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!50503 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;

--
-- Table structure for table `visitor_types`
--

DROP TABLE IF EXISTS `visitor_types`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!50503 SET character_set_client = utf8mb4 */;
CREATE TABLE `visitor_types` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `key` varchar(64) NOT NULL,
  `name_i18n` json NOT NULL,
  `flow` json DEFAULT NULL,
  `task_templates` json DEFAULT NULL,
  `send_wifi` tinyint(1) NOT NULL DEFAULT '1',
  `send_policy` tinyint(1) NOT NULL DEFAULT '1',
  `send_safety_docs` tinyint(1) NOT NULL DEFAULT '0',
  `group_visit` tinyint(1) NOT NULL DEFAULT '0',
  `access_profile` varchar(255) DEFAULT NULL,
  `print_label` tinyint(1) NOT NULL DEFAULT '0',
  `announce_default` tinyint(1) NOT NULL DEFAULT '0',
  `position` int NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `flow_rules` json DEFAULT NULL,
  `safety_text_i18n` json DEFAULT NULL,
  `safety_frequency` varchar(16) NOT NULL DEFAULT 'every',
  `questionnaire` tinyint(1) NOT NULL DEFAULT '0',
  `document_requests` json DEFAULT NULL,
  `label_fields` json DEFAULT NULL,
  `requires_approval` tinyint(1) NOT NULL DEFAULT '0',
  `safety_doc_i18n` json DEFAULT NULL,
  `retired_at` datetime(6) DEFAULT NULL,
  `active_key` varchar(64) GENERATED ALWAYS AS ((case when (`retired_at` is null) then `key` end)) STORED,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visitor_types_on_public_id` (`public_id`),
  UNIQUE KEY `index_visitor_types_on_tenant_id_and_active_key` (`tenant_id`,`active_key`),
  KEY `index_visitor_types_on_tenant_id` (`tenant_id`),
  KEY `index_visitor_types_on_tenant_id_and_key` (`tenant_id`,`key`)
) ENGINE=InnoDB AUTO_INCREMENT=2 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;

--
-- Dumping data for table `visitor_types`
--

LOCK TABLES `visitor_types` WRITE;
/*!40000 ALTER TABLE `visitor_types` DISABLE KEYS */;
INSERT INTO `visitor_types` (`id`, `tenant_id`, `public_id`, `key`, `name_i18n`, `flow`, `task_templates`, `send_wifi`, `send_policy`, `send_safety_docs`, `group_visit`, `access_profile`, `print_label`, `announce_default`, `position`, `created_at`, `updated_at`, `flow_rules`, `safety_text_i18n`, `safety_frequency`, `questionnaire`, `document_requests`, `label_fields`, `requires_approval`, `safety_doc_i18n`, `retired_at`) VALUES (1,1,'vt_essai','visiteur','{}',NULL,NULL,1,1,0,0,NULL,0,0,0,'2026-12-09 23:19:08.000000','2026-12-09 23:19:08.000000',NULL,NULL,'every',0,NULL,NULL,0,NULL,NULL);
/*!40000 ALTER TABLE `visitor_types` ENABLE KEYS */;
UNLOCK TABLES;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

-- Dump completed on 2026-12-09 23:19:08
