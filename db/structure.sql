
/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;
DROP TABLE IF EXISTS `active_storage_attachments`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `active_storage_attachments` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `name` varchar(255) NOT NULL,
  `record_type` varchar(255) NOT NULL,
  `record_id` bigint NOT NULL,
  `blob_id` bigint NOT NULL,
  `created_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_active_storage_attachments_uniqueness` (`record_type`,`record_id`,`name`,`blob_id`),
  KEY `index_active_storage_attachments_on_blob_id` (`blob_id`),
  CONSTRAINT `fk_rails_c3b3935057` FOREIGN KEY (`blob_id`) REFERENCES `active_storage_blobs` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `active_storage_blobs`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `active_storage_blobs` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `key` varchar(255) NOT NULL,
  `filename` varchar(255) NOT NULL,
  `content_type` varchar(255) DEFAULT NULL,
  `metadata` text,
  `service_name` varchar(255) NOT NULL,
  `byte_size` bigint NOT NULL,
  `checksum` varchar(255) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_active_storage_blobs_on_key` (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `active_storage_variant_records`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `active_storage_variant_records` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `blob_id` bigint NOT NULL,
  `variation_digest` varchar(255) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_active_storage_variant_records_uniqueness` (`blob_id`,`variation_digest`),
  CONSTRAINT `fk_rails_993965df05` FOREIGN KEY (`blob_id`) REFERENCES `active_storage_blobs` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `api_tokens`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `api_tokens` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `name` varchar(255) NOT NULL,
  `token_digest` varchar(64) NOT NULL,
  `scopes` json NOT NULL,
  `expires_at` datetime(6) DEFAULT NULL,
  `revoked_at` datetime(6) DEFAULT NULL,
  `last_used_at` datetime(6) DEFAULT NULL,
  `created_by_id` bigint DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_api_tokens_on_token_digest` (`token_digest`),
  UNIQUE KEY `index_api_tokens_on_tenant_id_and_name` (`tenant_id`,`name`),
  UNIQUE KEY `index_api_tokens_on_public_id` (`public_id`),
  KEY `index_api_tokens_on_tenant_id` (`tenant_id`),
  KEY `index_api_tokens_on_created_by_id` (`created_by_id`),
  CONSTRAINT `fk_rails_3d47d92f6b` FOREIGN KEY (`created_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_ce1100e505` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `ar_internal_metadata`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `ar_internal_metadata` (
  `key` varchar(255) NOT NULL,
  `value` varchar(255) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `audit_anchors`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `audit_anchors` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint DEFAULT NULL,
  `events_count` bigint NOT NULL DEFAULT '0',
  `last_digest` varchar(64) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_audit_anchors_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_c07c509d61` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `audit_events`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `audit_events` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint DEFAULT NULL,
  `actor_type` varchar(32) DEFAULT NULL,
  `actor_id` bigint DEFAULT NULL,
  `actor_label` varchar(255) DEFAULT NULL,
  `action` varchar(64) NOT NULL,
  `subject_type` varchar(64) DEFAULT NULL,
  `subject_id` bigint DEFAULT NULL,
  `before` text,
  `after` text,
  `ip` varchar(45) DEFAULT NULL,
  `user_agent` varchar(255) DEFAULT NULL,
  `request_id` varchar(64) DEFAULT NULL,
  `occurred_at` datetime(6) NOT NULL,
  `prev_digest` varchar(64) DEFAULT NULL,
  `digest` varchar(64) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `index_audit_events_on_tenant_id` (`tenant_id`),
  KEY `index_audit_events_on_tenant_id_and_occurred_at` (`tenant_id`,`occurred_at`),
  KEY `index_audit_events_on_tenant_id_and_action` (`tenant_id`,`action`),
  KEY `index_audit_events_on_subject_type_and_subject_id` (`subject_type`,`subject_id`),
  KEY `index_audit_events_on_actor_type_and_actor_id` (`actor_type`,`actor_id`),
  CONSTRAINT `fk_rails_fcd253d0d8` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `audit_events_no_update` BEFORE UPDATE ON `audit_events` FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'audit_events is append-only (SECU-06)' 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `audit_events_no_delete` BEFORE DELETE ON `audit_events` FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'audit_events is append-only (SECU-06)' 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
DROP TABLE IF EXISTS `badges`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `badges` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `check_in_id` bigint NOT NULL,
  `external_ref` varchar(255) DEFAULT NULL,
  `person_ref` varchar(255) DEFAULT NULL,
  `access_profile` varchar(255) DEFAULT NULL,
  `adapter` varchar(32) DEFAULT NULL,
  `issued_at` datetime(6) DEFAULT NULL,
  `valid_until` datetime(6) DEFAULT NULL,
  `revoke_requested_at` datetime(6) DEFAULT NULL,
  `revoke_reason` varchar(32) DEFAULT NULL,
  `deactivated_at` datetime(6) DEFAULT NULL,
  `sync_state` varchar(16) NOT NULL DEFAULT 'pending',
  `sync_error` text,
  `attempts` int NOT NULL DEFAULT '0',
  `next_attempt_at` datetime(6) DEFAULT NULL,
  `failing_since` datetime(6) DEFAULT NULL,
  `alerted_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `index_badges_on_tenant_id` (`tenant_id`),
  KEY `index_badges_on_check_in_id` (`check_in_id`),
  KEY `index_badges_on_tenant_id_and_sync_state` (`tenant_id`,`sync_state`),
  KEY `index_badges_on_tenant_id_and_valid_until` (`tenant_id`,`valid_until`),
  CONSTRAINT `fk_rails_3341da76ff` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`),
  CONSTRAINT `fk_rails_f963a8a0b3` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `check_ins`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `check_ins` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `visit_id` bigint NOT NULL,
  `visitor_id` bigint NOT NULL,
  `site_id` bigint NOT NULL,
  `kiosk_id` bigint DEFAULT NULL,
  `arrived_at` datetime(6) NOT NULL,
  `left_at` datetime(6) DEFAULT NULL,
  `origin` varchar(16) NOT NULL DEFAULT 'kiosk',
  `data` text,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `departure_origin` varchar(16) DEFAULT NULL,
  `skipped_screens` json DEFAULT NULL,
  `safety_viewed_at` datetime(6) DEFAULT NULL,
  `photo_consent_at` datetime(6) DEFAULT NULL,
  `photo_consent_sha256` varchar(64) DEFAULT NULL,
  `overstay_alerted_at` datetime(6) DEFAULT NULL,
  `entrance_key` varchar(32) DEFAULT NULL,
  `left_recorded_at` datetime(6) DEFAULT NULL,
  `open_visitor_id` bigint GENERATED ALWAYS AS ((case when (`left_at` is null) then `visitor_id` end)) STORED,
  `badge_number` varchar(40) DEFAULT NULL,
  `journey_version_id` bigint DEFAULT NULL,
  `declared_salutation` varchar(2) DEFAULT NULL,
  `declared_company` text,
  `declared_job_title` text,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_check_ins_on_public_id` (`public_id`),
  UNIQUE KEY `index_check_ins_one_open` (`tenant_id`,`site_id`,`open_visitor_id`),
  KEY `index_check_ins_on_tenant_id` (`tenant_id`),
  KEY `index_check_ins_on_visit_id` (`visit_id`),
  KEY `index_check_ins_on_visitor_id` (`visitor_id`),
  KEY `index_check_ins_on_site_id` (`site_id`),
  KEY `index_check_ins_on_kiosk_id` (`kiosk_id`),
  KEY `index_check_ins_on_site_id_and_arrived_at` (`site_id`,`arrived_at`),
  KEY `index_check_ins_on_tenant_id_and_left_at` (`tenant_id`,`left_at`),
  KEY `index_check_ins_on_site_id_and_badge_number` (`site_id`,`badge_number`),
  KEY `index_check_ins_on_journey_version_id` (`journey_version_id`),
  CONSTRAINT `fk_rails_122f543ffd` FOREIGN KEY (`kiosk_id`) REFERENCES `kiosks` (`id`),
  CONSTRAINT `fk_rails_381f0953e0` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_98821f642d` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`),
  CONSTRAINT `fk_rails_9e9978a707` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_b547c16b0e` FOREIGN KEY (`journey_version_id`) REFERENCES `journey_versions` (`id`),
  CONSTRAINT `fk_rails_e401091013` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `contractor_stats`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `contractor_stats` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `site_id` bigint NOT NULL,
  `day` date NOT NULL,
  `visitor_type_id` bigint NOT NULL,
  `company` text,
  `stays` int NOT NULL DEFAULT '0',
  `people` int NOT NULL DEFAULT '0',
  `minutes` int NOT NULL DEFAULT '0',
  `open` int NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `index_contractor_stats_on_tenant_id` (`tenant_id`),
  KEY `index_contractor_stats_on_site_id` (`site_id`),
  KEY `index_contractor_stats_on_visitor_type_id` (`visitor_type_id`),
  KEY `index_contractor_stats_on_tenant_id_and_day_and_site_id` (`tenant_id`,`day`,`site_id`),
  CONSTRAINT `fk_rails_53da7cae50` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_9a9d31a50f` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_b3b8602644` FOREIGN KEY (`visitor_type_id`) REFERENCES `visitor_types` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `daily_stats`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `daily_stats` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `site_id` bigint NOT NULL,
  `day` date NOT NULL,
  `visitor_type_id` bigint NOT NULL,
  `host_user_id` bigint NOT NULL,
  `visits` int NOT NULL DEFAULT '0',
  `cancelled` int NOT NULL DEFAULT '0',
  `arrivals` int NOT NULL DEFAULT '0',
  `announced_arrivals` int NOT NULL DEFAULT '0',
  `kiosk_arrivals` int NOT NULL DEFAULT '0',
  `desk_arrivals` int NOT NULL DEFAULT '0',
  `policy_required` int NOT NULL DEFAULT '0',
  `policy_signed` int NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `no_shows` int NOT NULL DEFAULT '0',
  `arrivals_by_hour` json DEFAULT NULL,
  `stay_minutes` int NOT NULL DEFAULT '0',
  `stays` int NOT NULL DEFAULT '0',
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_daily_stats_unique` (`tenant_id`,`day`,`site_id`,`visitor_type_id`,`host_user_id`),
  KEY `index_daily_stats_on_tenant_id` (`tenant_id`),
  KEY `index_daily_stats_on_site_id` (`site_id`),
  KEY `index_daily_stats_on_visitor_type_id` (`visitor_type_id`),
  KEY `index_daily_stats_on_host_user_id` (`host_user_id`),
  CONSTRAINT `fk_rails_0dce800e24` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_3ae661b4d6` FOREIGN KEY (`host_user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_b782f3c737` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_e21c435904` FOREIGN KEY (`visitor_type_id`) REFERENCES `visitor_types` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `email_templates`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `email_templates` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `template` varchar(64) NOT NULL,
  `locale` varchar(5) NOT NULL,
  `subject` varchar(150) DEFAULT NULL,
  `intro` text,
  `outro` text,
  `attach_plans` tinyint(1) NOT NULL DEFAULT '1',
  `attach_policies` tinyint(1) NOT NULL DEFAULT '1',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `body_doc` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_email_templates_on_tenant_id_and_template_and_locale` (`tenant_id`,`template`,`locale`),
  KEY `index_email_templates_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_daf26e0234` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `employee_presences`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `employee_presences` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `user_id` bigint NOT NULL,
  `arrived_at` datetime(6) NOT NULL,
  `left_at` datetime(6) DEFAULT NULL,
  `origin` varchar(16) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `open_user_id` bigint GENERATED ALWAYS AS ((case when (`left_at` is null) then `user_id` end)) STORED,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_employee_presences_on_public_id` (`public_id`),
  UNIQUE KEY `index_employee_presences_one_open` (`tenant_id`,`site_id`,`open_user_id`),
  KEY `index_employee_presences_on_tenant_id` (`tenant_id`),
  KEY `index_employee_presences_on_site_id` (`site_id`),
  KEY `index_employee_presences_on_user_id` (`user_id`),
  KEY `idx_on_site_id_tenant_id_arrived_at_64f8c4124a` (`site_id`,`tenant_id`,`arrived_at`),
  CONSTRAINT `fk_rails_347fc44b47` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_cef296e4d7` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_d258972773` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `employee_qr_codes`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `employee_qr_codes` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `user_id` bigint NOT NULL,
  `issued_at` datetime(6) NOT NULL,
  `revoked_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_employee_qr_codes_on_public_id` (`public_id`),
  KEY `index_employee_qr_codes_on_tenant_id` (`tenant_id`),
  KEY `index_employee_qr_codes_on_user_id` (`user_id`),
  CONSTRAINT `fk_rails_08f78257ea` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_f1bae0f0b8` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `evacuation_sms`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `evacuation_sms` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `evacuation_id` bigint NOT NULL,
  `check_in_id` bigint NOT NULL,
  `notification_id` bigint DEFAULT NULL,
  `status` varchar(16) NOT NULL DEFAULT 'pending',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_evacuation_sms_on_evacuation_id_and_check_in_id` (`evacuation_id`,`check_in_id`),
  KEY `index_evacuation_sms_on_tenant_id` (`tenant_id`),
  KEY `index_evacuation_sms_on_evacuation_id` (`evacuation_id`),
  KEY `index_evacuation_sms_on_check_in_id` (`check_in_id`),
  KEY `index_evacuation_sms_on_notification_id` (`notification_id`),
  CONSTRAINT `fk_rails_3206a095d4` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rails_a103ffa3bb` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_ba047c283a` FOREIGN KEY (`notification_id`) REFERENCES `notifications` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_c7093b3256` FOREIGN KEY (`evacuation_id`) REFERENCES `evacuations` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `evacuation_staff`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `evacuation_staff` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `evacuation_id` bigint NOT NULL,
  `site_staff_id` bigint NOT NULL,
  `name` text NOT NULL,
  `department` varchar(120) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_evacuation_staff_on_evacuation_id_and_site_staff_id` (`evacuation_id`,`site_staff_id`),
  KEY `index_evacuation_staff_on_tenant_id` (`tenant_id`),
  KEY `index_evacuation_staff_on_evacuation_id` (`evacuation_id`),
  KEY `index_evacuation_staff_on_site_staff_id` (`site_staff_id`),
  CONSTRAINT `fk_rails_12fdd87a8b` FOREIGN KEY (`site_staff_id`) REFERENCES `site_staff` (`id`),
  CONSTRAINT `fk_rails_54ea8ee106` FOREIGN KEY (`evacuation_id`) REFERENCES `evacuations` (`id`),
  CONSTRAINT `fk_rails_f5cac1764e` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `evacuations`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `evacuations` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `site_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `started_at` datetime(6) NOT NULL,
  `ended_at` datetime(6) DEFAULT NULL,
  `drill` tinyint(1) NOT NULL DEFAULT '0',
  `triggered_by_id` bigint DEFAULT NULL,
  `report` json DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `ongoing_site_id` bigint GENERATED ALWAYS AS ((case when (`ended_at` is null) then `site_id` end)) STORED,
  `sms_sent_at` datetime(6) DEFAULT NULL,
  `sms_count` int DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_evacuations_on_public_id` (`public_id`),
  UNIQUE KEY `index_evacuations_on_ongoing_site_id` (`ongoing_site_id`),
  KEY `index_evacuations_on_tenant_id` (`tenant_id`),
  KEY `index_evacuations_on_site_id` (`site_id`),
  KEY `index_evacuations_on_triggered_by_id` (`triggered_by_id`),
  KEY `index_evacuations_on_site_id_and_started_at` (`site_id`,`started_at`),
  KEY `index_evacuations_on_site_id_and_ended_at` (`site_id`,`ended_at`),
  CONSTRAINT `fk_rails_43d4ac9b8e` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_8a69e03f89` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_8d4dc2c9b4` FOREIGN KEY (`triggered_by_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `export_links`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `export_links` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `scheduled_export_id` bigint NOT NULL,
  `token_digest` varchar(64) NOT NULL,
  `period_from` date NOT NULL,
  `period_to` date NOT NULL,
  `uses_left` int NOT NULL DEFAULT '3',
  `expires_at` datetime(6) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_export_links_on_token_digest` (`token_digest`),
  KEY `index_export_links_on_tenant_id` (`tenant_id`),
  KEY `index_export_links_on_scheduled_export_id` (`scheduled_export_id`),
  CONSTRAINT `fk_rails_13ee20f808` FOREIGN KEY (`scheduled_export_id`) REFERENCES `scheduled_exports` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rails_c2b5ec0e3e` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `form_fields`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `form_fields` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `visitor_type_id` bigint NOT NULL,
  `key` varchar(64) NOT NULL,
  `label_i18n` json NOT NULL,
  `kind` varchar(16) NOT NULL,
  `options` json DEFAULT NULL,
  `requirement` varchar(16) NOT NULL DEFAULT 'optional',
  `position` int NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_form_fields_on_visitor_type_id_and_key` (`visitor_type_id`,`key`),
  KEY `index_form_fields_on_tenant_id` (`tenant_id`),
  KEY `index_form_fields_on_visitor_type_id` (`visitor_type_id`),
  KEY `index_form_fields_on_tenant_id_and_visitor_type_id` (`tenant_id`,`visitor_type_id`),
  CONSTRAINT `fk_rails_7235d25180` FOREIGN KEY (`visitor_type_id`) REFERENCES `visitor_types` (`id`),
  CONSTRAINT `fk_rails_c82b20421e` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `group_role_mappings`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `group_role_mappings` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `role_id` bigint NOT NULL,
  `group_dn` varchar(255) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `group_dn_display` varchar(255) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `idx_on_tenant_id_group_dn_role_id_3f698412b4` (`tenant_id`,`group_dn`,`role_id`),
  UNIQUE KEY `index_group_role_mappings_on_public_id` (`public_id`),
  KEY `index_group_role_mappings_on_tenant_id` (`tenant_id`),
  KEY `index_group_role_mappings_on_role_id` (`role_id`),
  CONSTRAINT `fk_rails_cb68f4f55d` FOREIGN KEY (`role_id`) REFERENCES `roles` (`id`),
  CONSTRAINT `fk_rails_d6fa92b68f` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `inbound_invitations`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `inbound_invitations` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `host_user_id` bigint NOT NULL,
  `visit_id` bigint DEFAULT NULL,
  `kind` varchar(16) NOT NULL,
  `status` varchar(16) NOT NULL DEFAULT 'pending',
  `ical_uid_digest` varchar(64) NOT NULL,
  `sequence` int NOT NULL DEFAULT '0',
  `message_digest` varchar(64) NOT NULL,
  `starts_at` datetime(6) DEFAULT NULL,
  `duration_min` int DEFAULT NULL,
  `subject` text,
  `location` text,
  `attendees` text,
  `sender_authenticated` tinyint(1) NOT NULL DEFAULT '0',
  `received_at` datetime(6) NOT NULL,
  `decided_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_inbound_invitations_on_public_id` (`public_id`),
  UNIQUE KEY `index_inbound_invitations_on_tenant_id_and_message_digest` (`tenant_id`,`message_digest`),
  KEY `index_inbound_invitations_on_tenant_id` (`tenant_id`),
  KEY `index_inbound_invitations_on_host_user_id` (`host_user_id`),
  KEY `index_inbound_invitations_on_visit_id` (`visit_id`),
  KEY `index_inbound_invitations_on_tenant_id_and_ical_uid_digest` (`tenant_id`,`ical_uid_digest`),
  KEY `idx_on_tenant_id_host_user_id_status_21da8d4567` (`tenant_id`,`host_user_id`,`status`),
  CONSTRAINT `fk_rails_8ce29ccf04` FOREIGN KEY (`host_user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_b4becc7385` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_e74446898c` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `journey_versions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `journey_versions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `visitor_type_id` bigint NOT NULL,
  `number` int DEFAULT NULL,
  `document` json NOT NULL,
  `sha256` varchar(64) NOT NULL,
  `author_id` bigint DEFAULT NULL,
  `frozen_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `draft_visitor_type_id` bigint GENERATED ALWAYS AS ((case when (`frozen_at` is null) then `visitor_type_id` end)) STORED,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_journey_versions_on_public_id` (`public_id`),
  UNIQUE KEY `index_journey_versions_on_draft_visitor_type_id` (`draft_visitor_type_id`),
  UNIQUE KEY `index_journey_versions_on_visitor_type_id_and_number` (`visitor_type_id`,`number`),
  KEY `index_journey_versions_on_tenant_id` (`tenant_id`),
  KEY `index_journey_versions_on_author_id` (`author_id`),
  CONSTRAINT `fk_rails_d321b857a2` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `journey_versions_no_update` BEFORE UPDATE ON `journey_versions` FOR EACH ROW BEGIN
  IF OLD.frozen_at IS NOT NULL OR NOT (NEW.id <=> OLD.id AND NEW.tenant_id <=> OLD.tenant_id AND NEW.public_id <=> OLD.public_id AND NEW.visitor_type_id <=> OLD.visitor_type_id AND NEW.created_at <=> OLD.created_at) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'journey_versions: frozen versions are append-only (V2-14)';
  END IF;
END 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `journey_versions_no_delete` BEFORE DELETE ON `journey_versions` FOR EACH ROW BEGIN
  IF OLD.frozen_at IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'journey_versions: frozen versions are append-only (V2-14)';
  END IF;
END 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
DROP TABLE IF EXISTS `kiosk_layouts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `kiosk_layouts` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `document` json NOT NULL,
  `lock_version` int NOT NULL DEFAULT '0',
  `updated_by_id` bigint DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_kiosk_layouts_on_public_id` (`public_id`),
  UNIQUE KEY `index_kiosk_layouts_on_tenant_id_and_site_id` (`tenant_id`,`site_id`),
  KEY `index_kiosk_layouts_on_tenant_id` (`tenant_id`),
  KEY `index_kiosk_layouts_on_site_id` (`site_id`),
  KEY `index_kiosk_layouts_on_updated_by_id` (`updated_by_id`),
  CONSTRAINT `fk_rails_544a5ed9fa` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_8fad3c30b5` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_c7df626b7b` FOREIGN KEY (`updated_by_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `kiosk_releases`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `kiosk_releases` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `number` int NOT NULL,
  `state` varchar(16) NOT NULL,
  `snapshot` json NOT NULL,
  `snapshot_sha256` varchar(64) NOT NULL,
  `publish_at` datetime(6) NOT NULL,
  `published_at` datetime(6) DEFAULT NULL,
  `superseded_at` datetime(6) DEFAULT NULL,
  `cancelled_at` datetime(6) DEFAULT NULL,
  `author_id` bigint DEFAULT NULL,
  `cancelled_by_id` bigint DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `scheduled_site_id` bigint GENERATED ALWAYS AS ((case when (`state` = _utf8mb4'scheduled') then `site_id` end)) STORED,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_kiosk_releases_on_public_id` (`public_id`),
  UNIQUE KEY `index_kiosk_releases_on_tenant_id_and_site_id_and_number` (`tenant_id`,`site_id`,`number`),
  UNIQUE KEY `index_kiosk_releases_one_scheduled` (`tenant_id`,`scheduled_site_id`),
  KEY `index_kiosk_releases_on_tenant_id` (`tenant_id`),
  KEY `index_kiosk_releases_on_site_id` (`site_id`),
  KEY `index_kiosk_releases_on_author_id` (`author_id`),
  KEY `index_kiosk_releases_on_cancelled_by_id` (`cancelled_by_id`),
  KEY `index_kiosk_releases_effective` (`tenant_id`,`site_id`,`state`,`publish_at`),
  CONSTRAINT `fk_rails_53e8029627` FOREIGN KEY (`author_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_69c98c621b` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_86df9f6e55` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_f14bbe36c5` FOREIGN KEY (`cancelled_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `kiosk_releases_state` CHECK ((`state` in (_utf8mb4'scheduled',_utf8mb4'published',_utf8mb4'superseded',_utf8mb4'cancelled')))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `kiosk_releases_immutable` BEFORE UPDATE ON `kiosk_releases` FOR EACH ROW BEGIN
  IF NOT (NEW.id <=> OLD.id AND NEW.tenant_id <=> OLD.tenant_id AND NEW.site_id <=> OLD.site_id AND NEW.public_id <=> OLD.public_id AND NEW.number <=> OLD.number AND NEW.snapshot <=> OLD.snapshot AND NEW.snapshot_sha256 <=> OLD.snapshot_sha256 AND NEW.author_id <=> OLD.author_id AND NEW.created_at <=> OLD.created_at) OR (NOT (NEW.publish_at <=> OLD.publish_at) AND OLD.state <> 'scheduled')
     OR NOT (NEW.state = OLD.state OR (OLD.state = 'scheduled' AND NEW.state IN ('published','cancelled')) OR (OLD.state = 'published' AND NEW.state = 'superseded')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'kiosk_releases snapshot is immutable (V2-18)';
  END IF;
END 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `kiosk_releases_no_delete` BEFORE DELETE ON `kiosk_releases` FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'kiosk_releases snapshot is immutable (V2-18)' 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
DROP TABLE IF EXISTS `kiosk_remote_sessions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `kiosk_remote_sessions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `kiosk_id` bigint NOT NULL,
  `token_digest` varchar(64) NOT NULL,
  `phone_digest` varchar(64) DEFAULT NULL,
  `expires_at` datetime(6) NOT NULL,
  `opened_at` datetime(6) DEFAULT NULL,
  `used_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_kiosk_remote_sessions_on_token_digest` (`token_digest`),
  KEY `index_kiosk_remote_sessions_on_kiosk_id` (`kiosk_id`),
  CONSTRAINT `fk_rails_051182f3d5` FOREIGN KEY (`kiosk_id`) REFERENCES `kiosks` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `kiosks`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `kiosks` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `name` varchar(255) NOT NULL,
  `device_token_digest` varchar(64) DEFAULT NULL,
  `activation_code_digest` varchar(64) DEFAULT NULL,
  `activation_expires_at` datetime(6) DEFAULT NULL,
  `activated_at` datetime(6) DEFAULT NULL,
  `revoked_at` datetime(6) DEFAULT NULL,
  `last_seen_at` datetime(6) DEFAULT NULL,
  `printer_name` varchar(255) DEFAULT NULL,
  `user_agent` varchar(255) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `entrance_key` varchar(32) DEFAULT NULL,
  `applied_config_version` varchar(16) DEFAULT NULL,
  `applied_at` datetime(6) DEFAULT NULL,
  `busy_since` datetime(6) DEFAULT NULL,
  `failed_config_version` varchar(16) DEFAULT NULL,
  `failed_at` datetime(6) DEFAULT NULL,
  `applied_releases` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_kiosks_on_public_id` (`public_id`),
  UNIQUE KEY `index_kiosks_on_device_token_digest` (`device_token_digest`),
  UNIQUE KEY `index_kiosks_on_activation_code_digest` (`activation_code_digest`),
  KEY `index_kiosks_on_site_id` (`site_id`),
  CONSTRAINT `fk_rails_708526bf19` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `notification_preferences`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `notification_preferences` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `user_id` bigint NOT NULL,
  `email` tinyint(1) NOT NULL DEFAULT '1',
  `teams` tinyint(1) NOT NULL DEFAULT '0',
  `delegate_user_id` bigint DEFAULT NULL,
  `delegated_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_notification_preferences_on_tenant_id_and_user_id` (`tenant_id`,`user_id`),
  KEY `index_notification_preferences_on_tenant_id` (`tenant_id`),
  KEY `index_notification_preferences_on_user_id` (`user_id`),
  KEY `index_notification_preferences_on_delegate_user_id` (`delegate_user_id`),
  CONSTRAINT `fk_rails_0f73bcc9de` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_4fda84d054` FOREIGN KEY (`delegate_user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_9503aade25` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `notifications`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `notifications` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `visit_id` bigint DEFAULT NULL,
  `channel` varchar(16) NOT NULL,
  `recipient` text,
  `template` varchar(255) NOT NULL,
  `locale` varchar(5) NOT NULL DEFAULT 'fr',
  `status` varchar(16) NOT NULL DEFAULT 'queued',
  `attempts` int NOT NULL DEFAULT '0',
  `provider_ref` varchar(255) DEFAULT NULL,
  `error` text,
  `sent_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `simulated` tinyint(1) NOT NULL DEFAULT '0',
  `demo_body` text,
  `demo_email` text,
  `demo_relay` varchar(32) DEFAULT NULL,
  `cc` text,
  PRIMARY KEY (`id`),
  KEY `index_notifications_on_tenant_id` (`tenant_id`),
  KEY `index_notifications_on_visit_id` (`visit_id`),
  KEY `index_notifications_on_tenant_id_and_status` (`tenant_id`,`status`),
  CONSTRAINT `fk_rails_6a1eef6c71` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_7c99fe0556` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `parcels`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `parcels` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `recipient_user_id` bigint NOT NULL,
  `carrier` varchar(60) NOT NULL,
  `reference` text,
  `status` varchar(16) NOT NULL DEFAULT 'awaiting',
  `received_at` datetime(6) NOT NULL,
  `received_by_id` bigint DEFAULT NULL,
  `notified_at` datetime(6) DEFAULT NULL,
  `reminders_count` int NOT NULL DEFAULT '0',
  `last_reminded_at` datetime(6) DEFAULT NULL,
  `closed_at` datetime(6) DEFAULT NULL,
  `closed_by_id` bigint DEFAULT NULL,
  `collector_name` text,
  `signature_sha256` varchar(64) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_parcels_on_public_id` (`public_id`),
  KEY `index_parcels_on_tenant_id` (`tenant_id`),
  KEY `index_parcels_on_site_id` (`site_id`),
  KEY `index_parcels_on_recipient_user_id` (`recipient_user_id`),
  KEY `index_parcels_on_received_by_id` (`received_by_id`),
  KEY `index_parcels_on_closed_by_id` (`closed_by_id`),
  KEY `index_parcels_on_tenant_id_and_status_and_site_id` (`tenant_id`,`status`,`site_id`),
  CONSTRAINT `fk_rails_10ca938dfa` FOREIGN KEY (`received_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_3a9106b68b` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_43ef912318` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_9988787710` FOREIGN KEY (`recipient_user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_f8ffed5e30` FOREIGN KEY (`closed_by_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `policies`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `policies` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `kind` varchar(16) NOT NULL,
  `title_i18n` json NOT NULL,
  `body_i18n` json NOT NULL,
  `version` int NOT NULL DEFAULT '1',
  `validity_days` int NOT NULL DEFAULT '365',
  `active` tinyint(1) NOT NULL DEFAULT '1',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `body_format` varchar(8) NOT NULL DEFAULT 'markdown',
  `body_doc_i18n` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_policies_on_public_id` (`public_id`),
  UNIQUE KEY `index_policies_on_tenant_id_and_kind_and_version` (`tenant_id`,`kind`,`version`),
  KEY `index_policies_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_75302ebabf` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `retention_rules`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `retention_rules` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `data_type` varchar(32) NOT NULL,
  `days` int NOT NULL,
  `last_purge_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_retention_rules_on_tenant_id_and_data_type` (`tenant_id`,`data_type`),
  KEY `index_retention_rules_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_a46dfcd7e1` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `rich_text_assets`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `rich_text_assets` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `filename` varchar(120) NOT NULL,
  `content_type` varchar(32) NOT NULL,
  `byte_size` int NOT NULL,
  `width` int NOT NULL,
  `height` int NOT NULL,
  `sha256` varchar(64) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_rich_text_assets_on_public_id` (`public_id`),
  KEY `index_rich_text_assets_on_tenant_id` (`tenant_id`),
  KEY `index_rich_text_assets_on_tenant_id_and_sha256` (`tenant_id`,`sha256`),
  CONSTRAINT `fk_rails_805c260c4d` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `role_assignments`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `role_assignments` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `user_id` bigint NOT NULL,
  `role_id` bigint NOT NULL,
  `source` varchar(16) NOT NULL DEFAULT 'manual',
  `ad_group_dn` varchar(255) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_role_assignments_on_tenant_id_and_user_id_and_role_id` (`tenant_id`,`user_id`,`role_id`),
  KEY `index_role_assignments_on_tenant_id` (`tenant_id`),
  KEY `index_role_assignments_on_user_id` (`user_id`),
  KEY `index_role_assignments_on_role_id` (`role_id`),
  KEY `index_role_assignments_on_tenant_id_and_user_id` (`tenant_id`,`user_id`),
  CONSTRAINT `fk_rails_62bfe9a4bf` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_8ddd873ee0` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_e4bfc1cd2c` FOREIGN KEY (`role_id`) REFERENCES `roles` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `roles`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `roles` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint DEFAULT NULL,
  `key` varchar(64) NOT NULL,
  `name_i18n` json NOT NULL,
  `permissions` json NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_roles_on_tenant_id_and_key` (`tenant_id`,`key`),
  KEY `index_roles_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_d7321fcec4` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `roll_call_marks`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `roll_call_marks` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `evacuation_id` bigint NOT NULL,
  `check_in_id` bigint DEFAULT NULL,
  `marked_safe_at` datetime(6) NOT NULL,
  `marked_by_id` bigint DEFAULT NULL,
  `assembly_point` varchar(255) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `employee_presence_id` bigint DEFAULT NULL,
  `site_staff_id` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_roll_call_marks_on_evacuation_id_and_check_in_id` (`evacuation_id`,`check_in_id`),
  UNIQUE KEY `idx_on_evacuation_id_employee_presence_id_6c6c9a7987` (`evacuation_id`,`employee_presence_id`),
  UNIQUE KEY `index_roll_call_marks_on_evacuation_id_and_site_staff_id` (`evacuation_id`,`site_staff_id`),
  KEY `index_roll_call_marks_on_tenant_id` (`tenant_id`),
  KEY `index_roll_call_marks_on_evacuation_id` (`evacuation_id`),
  KEY `index_roll_call_marks_on_check_in_id` (`check_in_id`),
  KEY `index_roll_call_marks_on_marked_by_id` (`marked_by_id`),
  KEY `index_roll_call_marks_on_employee_presence_id` (`employee_presence_id`),
  KEY `index_roll_call_marks_on_site_staff_id` (`site_staff_id`),
  CONSTRAINT `fk_rails_39ce86136f` FOREIGN KEY (`site_staff_id`) REFERENCES `site_staff` (`id`),
  CONSTRAINT `fk_rails_742f42b9f3` FOREIGN KEY (`employee_presence_id`) REFERENCES `employee_presences` (`id`),
  CONSTRAINT `fk_rails_91ae3b4afb` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_a3aa4a4e39` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`),
  CONSTRAINT `fk_rails_b9792ffd85` FOREIGN KEY (`marked_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_bf52d6a03b` FOREIGN KEY (`evacuation_id`) REFERENCES `evacuations` (`id`),
  CONSTRAINT `roll_call_marks_one_subject` CHECK (((((`check_in_id` is not null) + (`employee_presence_id` is not null)) + (`site_staff_id` is not null)) = 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `scheduled_exports`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `scheduled_exports` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `user_id` bigint NOT NULL,
  `site_id` bigint DEFAULT NULL,
  `frequency` varchar(16) NOT NULL,
  `last_run_at` datetime(6) DEFAULT NULL,
  `last_period_to` date DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `last_notification_id` bigint DEFAULT NULL,
  `period_attempts` int NOT NULL DEFAULT '0',
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_scheduled_exports_on_public_id` (`public_id`),
  KEY `index_scheduled_exports_on_tenant_id` (`tenant_id`),
  KEY `index_scheduled_exports_on_user_id` (`user_id`),
  KEY `index_scheduled_exports_on_site_id` (`site_id`),
  KEY `index_scheduled_exports_on_last_notification_id` (`last_notification_id`),
  CONSTRAINT `fk_rails_2db32d1208` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_7a03423518` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_977af274d9` FOREIGN KEY (`last_notification_id`) REFERENCES `notifications` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_f0ffc76fd8` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `schema_migrations`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `schema_migrations` (
  `version` varchar(255) NOT NULL,
  PRIMARY KEY (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sessions`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `sessions` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `user_id` bigint NOT NULL,
  `tenant_id` bigint DEFAULT NULL,
  `token_digest` varchar(64) NOT NULL,
  `ip` varchar(45) DEFAULT NULL,
  `user_agent` varchar(255) DEFAULT NULL,
  `expires_at` datetime(6) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_sessions_on_token_digest` (`token_digest`),
  KEY `index_sessions_on_user_id` (`user_id`),
  KEY `index_sessions_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_4cc5d929b0` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_758836b4f0` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `signatures`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `signatures` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `visitor_id` bigint NOT NULL,
  `policy_id` bigint NOT NULL,
  `policy_version` int NOT NULL,
  `policy_sha256` varchar(64) DEFAULT NULL,
  `image_sha256` varchar(64) DEFAULT NULL,
  `locale` varchar(5) DEFAULT NULL,
  `signed_at` datetime(6) NOT NULL,
  `expires_at` datetime(6) NOT NULL,
  `check_in_id` bigint DEFAULT NULL,
  `via` varchar(16) NOT NULL DEFAULT 'kiosk',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `index_signatures_on_tenant_id` (`tenant_id`),
  KEY `index_signatures_on_visitor_id` (`visitor_id`),
  KEY `index_signatures_on_policy_id` (`policy_id`),
  KEY `index_signatures_on_check_in_id` (`check_in_id`),
  KEY `index_signatures_on_visitor_id_and_policy_id_and_expires_at` (`visitor_id`,`policy_id`,`expires_at`),
  CONSTRAINT `fk_rails_4279e80fdd` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_50677f74f9` FOREIGN KEY (`policy_id`) REFERENCES `policies` (`id`),
  CONSTRAINT `fk_rails_52354824cc` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`),
  CONSTRAINT `fk_rails_970cdc0907` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `signatures_no_update` BEFORE UPDATE ON `signatures` FOR EACH ROW BEGIN
  IF NOT (OLD.image_sha256 IS NOT NULL AND NEW.image_sha256 IS NULL AND NEW.id <=> OLD.id AND NEW.tenant_id <=> OLD.tenant_id AND NEW.visitor_id <=> OLD.visitor_id AND NEW.policy_id <=> OLD.policy_id AND NEW.policy_version <=> OLD.policy_version AND NEW.policy_sha256 <=> OLD.policy_sha256 AND NEW.locale <=> OLD.locale AND NEW.signed_at <=> OLD.signed_at AND NEW.expires_at <=> OLD.expires_at AND NEW.check_in_id <=> OLD.check_in_id AND NEW.via <=> OLD.via AND NEW.created_at <=> OLD.created_at AND NEW.updated_at <=> OLD.updated_at) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'signatures is append-only (KIO-05)';
  END IF;
END 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
/*!50003 SET @saved_cs_client      = @@character_set_client */ ;
/*!50003 SET @saved_cs_results     = @@character_set_results */ ;
/*!50003 SET @saved_col_connection = @@collation_connection */ ;
/*!50003 SET character_set_client  = utf8mb4 */ ;
/*!50003 SET character_set_results = utf8mb4 */ ;
/*!50003 SET collation_connection  = utf8mb4_0900_ai_ci */ ;
/*!50003 SET @saved_sql_mode       = @@sql_mode */ ;
/*!50003 SET sql_mode              = 'STRICT_TRANS_TABLES,STRICT_ALL_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,TRADITIONAL,NO_ENGINE_SUBSTITUTION' */ ;
DELIMITER ;;
/*!50003 CREATE*/ /*!50003 TRIGGER `signatures_no_delete` BEFORE DELETE ON `signatures` FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'signatures is append-only (KIO-05)' 
*/;;
DELIMITER ;
/*!50003 SET sql_mode              = @saved_sql_mode */ ;
/*!50003 SET character_set_client  = @saved_cs_client */ ;
/*!50003 SET character_set_results = @saved_cs_results */ ;
/*!50003 SET collation_connection  = @saved_col_connection */ ;
DROP TABLE IF EXISTS `site_staff`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `site_staff` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `user_id` bigint DEFAULT NULL,
  `name` text NOT NULL,
  `department` varchar(120) DEFAULT NULL,
  `active` tinyint(1) NOT NULL DEFAULT '1',
  `deactivated_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_site_staff_on_public_id` (`public_id`),
  KEY `index_site_staff_on_tenant_id` (`tenant_id`),
  KEY `index_site_staff_on_site_id` (`site_id`),
  KEY `index_site_staff_on_user_id` (`user_id`),
  KEY `index_site_staff_on_site_id_and_tenant_id_and_active` (`site_id`,`tenant_id`,`active`),
  CONSTRAINT `fk_rails_4d28785dbe` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_579ff951af` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_8f47f24a5c` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `site_tenants`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `site_tenants` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `site_id` bigint NOT NULL,
  `tenant_id` bigint NOT NULL,
  `settings` json DEFAULT NULL,
  `primary` tinyint(1) NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `wifi_ssid` varchar(255) DEFAULT NULL,
  `wifi_passphrase` text,
  `wifi_passphrase_updated_at` datetime(6) DEFAULT NULL,
  `wifi_passphrase_pending` text,
  `wifi_passphrase_digests` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_site_tenants_on_site_id_and_tenant_id` (`site_id`,`tenant_id`),
  KEY `index_site_tenants_on_site_id` (`site_id`),
  KEY `index_site_tenants_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_0b15d1cad4` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_c291554a3f` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sites`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `sites` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `public_id` varchar(36) NOT NULL,
  `name` varchar(255) NOT NULL,
  `address` text,
  `time_zone` varchar(255) NOT NULL DEFAULT 'Europe/Zurich',
  `auto_checkout_at` time DEFAULT NULL,
  `assembly_points` json DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `entrances` json DEFAULT NULL,
  `retired_entrance_keys` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_sites_on_public_id` (`public_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sms_credits`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `sms_credits` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `scope` varchar(16) NOT NULL,
  `owner_id` bigint NOT NULL DEFAULT '0',
  `day` date NOT NULL,
  `used` int NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_sms_credits_on_scope_and_owner_id_and_day` (`scope`,`owner_id`,`day`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sso_domains`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `sso_domains` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `sso_provider_id` bigint NOT NULL,
  `domain` varchar(253) NOT NULL,
  `verified_at` datetime(6) DEFAULT NULL,
  `verified_by` varchar(16) DEFAULT NULL,
  `checked_at` datetime(6) DEFAULT NULL,
  `check_failed_since` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_sso_domains_on_public_id` (`public_id`),
  UNIQUE KEY `index_sso_domains_on_domain` (`domain`),
  KEY `index_sso_domains_on_tenant_id` (`tenant_id`),
  KEY `index_sso_domains_on_sso_provider_id` (`sso_provider_id`),
  CONSTRAINT `fk_rails_21968b59ec` FOREIGN KEY (`sso_provider_id`) REFERENCES `sso_providers` (`id`),
  CONSTRAINT `fk_rails_ee536ee1f1` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sso_identities`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `sso_identities` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `sso_provider_id` bigint NOT NULL,
  `user_id` bigint NOT NULL,
  `subject_digest` varchar(64) NOT NULL,
  `last_login_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_sso_identities_on_public_id` (`public_id`),
  UNIQUE KEY `index_sso_identities_on_sso_provider_id_and_subject_digest` (`sso_provider_id`,`subject_digest`),
  KEY `index_sso_identities_on_tenant_id` (`tenant_id`),
  KEY `index_sso_identities_on_sso_provider_id` (`sso_provider_id`),
  KEY `index_sso_identities_on_user_id` (`user_id`),
  CONSTRAINT `fk_rails_17bc75cfd1` FOREIGN KEY (`user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_60acd2558b` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_a03132ed52` FOREIGN KEY (`sso_provider_id`) REFERENCES `sso_providers` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `sso_providers`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `sso_providers` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `protocol` varchar(8) NOT NULL DEFAULT 'oidc',
  `enabled` tinyint(1) NOT NULL DEFAULT '0',
  `issuer` varchar(500) DEFAULT NULL,
  `client_id` varchar(200) DEFAULT NULL,
  `client_secret` text,
  `saml_idp_entity_id` varchar(500) DEFAULT NULL,
  `saml_idp_sso_url` varchar(500) DEFAULT NULL,
  `saml_idp_certificate` text,
  `saml_groups_attribute` varchar(255) DEFAULT NULL,
  `saml_login_attribute` varchar(255) DEFAULT NULL,
  `groups_claim` varchar(40) NOT NULL DEFAULT 'groups',
  `discovery` json DEFAULT NULL,
  `jwks` json DEFAULT NULL,
  `metadata_fetched_at` datetime(6) DEFAULT NULL,
  `metadata_failed_at` datetime(6) DEFAULT NULL,
  `metadata_error` varchar(80) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_sso_providers_on_tenant_id` (`tenant_id`),
  UNIQUE KEY `index_sso_providers_on_public_id` (`public_id`),
  CONSTRAINT `fk_rails_c741e9699f` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `tasks`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `tasks` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `visit_id` bigint NOT NULL,
  `visitor_id` bigint DEFAULT NULL,
  `label_i18n` json NOT NULL,
  `kind` varchar(16) NOT NULL DEFAULT 'checklist',
  `required` tinyint(1) NOT NULL DEFAULT '1',
  `confirmed_at` datetime(6) DEFAULT NULL,
  `confirmed_via` varchar(16) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `index_tasks_on_tenant_id` (`tenant_id`),
  KEY `index_tasks_on_visit_id` (`visit_id`),
  KEY `index_tasks_on_visitor_id` (`visitor_id`),
  CONSTRAINT `fk_rails_7e6355ed7a` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rails_8c575085af` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_c4ca39ccc2` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `tenants`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `tenants` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `public_id` varchar(36) NOT NULL,
  `name` varchar(255) NOT NULL,
  `slug` varchar(255) NOT NULL,
  `colors` json DEFAULT NULL,
  `locales` json NOT NULL,
  `default_locale` varchar(5) NOT NULL DEFAULT 'fr',
  `privacy_text` json DEFAULT NULL,
  `intranet_visitor_names` tinyint(1) NOT NULL DEFAULT '0',
  `intranet_visitor_names_since` datetime(6) DEFAULT NULL,
  `active` tinyint(1) NOT NULL DEFAULT '1',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `settings` json DEFAULT NULL,
  `photo_enabled` tinyint(1) NOT NULL DEFAULT '0',
  `sms_gateway_credentials` text,
  `contractor_company_stats` tinyint(1) NOT NULL DEFAULT '0',
  `two_factor_required` tinyint(1) NOT NULL DEFAULT '0',
  `visitor_search_tokens_ready_at` datetime(6) DEFAULT NULL,
  `visitor_search_tokens_last_id` bigint NOT NULL DEFAULT '0',
  `employee_presence_enabled` tinyint(1) NOT NULL DEFAULT '0',
  `internal_install` tinyint(1) NOT NULL DEFAULT '0',
  `policy_presign` tinyint(1) NOT NULL DEFAULT '1',
  `wallet_pass` tinyint(1) NOT NULL DEFAULT '0',
  `include_purpose` tinyint(1) NOT NULL DEFAULT '0',
  `badge_mode` varchar(16) NOT NULL DEFAULT 'number',
  `privacy_doc` json DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_tenants_on_public_id` (`public_id`),
  UNIQUE KEY `index_tenants_on_slug` (`slug`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `users`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `users` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `public_id` varchar(36) NOT NULL,
  `ad_guid` varchar(64) DEFAULT NULL,
  `login` varchar(255) NOT NULL,
  `name` varchar(255) NOT NULL,
  `email` varchar(255) DEFAULT NULL,
  `department` varchar(255) DEFAULT NULL,
  `phone` text,
  `manager_id` bigint DEFAULT NULL,
  `source` varchar(16) NOT NULL DEFAULT 'ldap',
  `active` tinyint(1) NOT NULL DEFAULT '1',
  `password_digest` varchar(255) DEFAULT NULL,
  `otp_secret` text,
  `otp_backup_codes` text,
  `otp_enabled_at` datetime(6) DEFAULT NULL,
  `last_login_at` datetime(6) DEFAULT NULL,
  `last_synced_at` datetime(6) DEFAULT NULL,
  `deactivated_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `otp_last_used_at` datetime(6) DEFAULT NULL,
  `failed_logins` int NOT NULL DEFAULT '0',
  `locked_at` datetime(6) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_users_on_public_id` (`public_id`),
  UNIQUE KEY `index_users_on_login` (`login`),
  UNIQUE KEY `index_users_on_ad_guid` (`ad_guid`),
  KEY `index_users_on_manager_id` (`manager_id`),
  KEY `index_users_on_email` (`email`),
  CONSTRAINT `fk_rails_cc166f32f0` FOREIGN KEY (`manager_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visit_links`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visit_links` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `visit_id` bigint NOT NULL,
  `visitor_id` bigint DEFAULT NULL,
  `purpose` varchar(16) NOT NULL,
  `token_digest` varchar(64) NOT NULL,
  `uses_left` int NOT NULL DEFAULT '1',
  `expires_at` datetime(6) NOT NULL,
  `used_at` datetime(6) DEFAULT NULL,
  `revoked_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `url_token` text,
  `revoked_reason` varchar(16) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visit_links_on_token_digest` (`token_digest`),
  KEY `index_visit_links_on_tenant_id` (`tenant_id`),
  KEY `index_visit_links_on_visit_id` (`visit_id`),
  KEY `index_visit_links_on_visitor_id` (`visitor_id`),
  KEY `index_visit_links_on_visit_id_and_purpose` (`visit_id`,`purpose`),
  CONSTRAINT `fk_rails_07242cf518` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_776d8bacb2` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`),
  CONSTRAINT `fk_rails_7b4177a76a` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visit_visitors`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visit_visitors` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `visit_id` bigint NOT NULL,
  `visitor_id` bigint NOT NULL,
  `status` varchar(16) NOT NULL DEFAULT 'expected',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `reminded_at` datetime(6) DEFAULT NULL,
  `questionnaire_data` text,
  `questionnaire_at` datetime(6) DEFAULT NULL,
  `sms_opt_in` tinyint(1) NOT NULL DEFAULT '0',
  `sms_phone` text,
  `locale` varchar(5) DEFAULT NULL,
  `sms_wifi_consent` tinyint(1) NOT NULL DEFAULT '0',
  `sms_phone_source` varchar(8) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visit_visitors_on_visit_id_and_visitor_id` (`visit_id`,`visitor_id`),
  UNIQUE KEY `index_visit_visitors_on_public_id` (`public_id`),
  KEY `index_visit_visitors_on_tenant_id` (`tenant_id`),
  KEY `index_visit_visitors_on_visit_id` (`visit_id`),
  KEY `index_visit_visitors_on_visitor_id` (`visitor_id`),
  CONSTRAINT `fk_rails_acd1f24d10` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`),
  CONSTRAINT `fk_rails_bf3f2da830` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_dbb1482640` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visitor_corrections`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visitor_corrections` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `visitor_id` bigint NOT NULL,
  `check_in_id` bigint NOT NULL,
  `proposed_changes` text NOT NULL,
  `kiosk_contact_created` tinyint(1) NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visitor_corrections_on_check_in_id` (`check_in_id`),
  UNIQUE KEY `index_visitor_corrections_on_public_id` (`public_id`),
  KEY `index_visitor_corrections_on_tenant_id` (`tenant_id`),
  KEY `index_visitor_corrections_on_visitor_id` (`visitor_id`),
  CONSTRAINT `fk_rails_0fc3ad6bcf` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rails_be9c928749` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rails_e77ccb57da` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visitor_documents`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visitor_documents` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `visit_visitor_id` bigint NOT NULL,
  `request_key` varchar(64) NOT NULL,
  `uploaded_at` datetime(6) NOT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visitor_documents_on_public_id` (`public_id`),
  UNIQUE KEY `index_visitor_documents_on_visit_visitor_id_and_request_key` (`visit_visitor_id`,`request_key`),
  KEY `index_visitor_documents_on_tenant_id` (`tenant_id`),
  KEY `index_visitor_documents_on_visit_visitor_id` (`visit_visitor_id`),
  CONSTRAINT `fk_rails_6d127d3ed8` FOREIGN KEY (`visit_visitor_id`) REFERENCES `visit_visitors` (`id`),
  CONSTRAINT `fk_rails_b24ee52f63` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visitor_search_tokens`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visitor_search_tokens` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `visitor_id` bigint NOT NULL,
  `token` varchar(255) NOT NULL,
  PRIMARY KEY (`id`),
  KEY `index_visitor_search_tokens_on_visitor_id` (`visitor_id`),
  KEY `index_visitor_search_tokens_on_tenant_id_and_token` (`tenant_id`,`token`),
  CONSTRAINT `fk_rails_02e7fa1592` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rails_260f43add2` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visitor_types`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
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
  KEY `index_visitor_types_on_tenant_id_and_key` (`tenant_id`,`key`),
  CONSTRAINT `fk_rails_9dabdf7df7` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visitors`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visitors` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `first_name` text,
  `last_name` text,
  `company` text,
  `email` text,
  `phone` text,
  `name_normalized` varchar(512) DEFAULT NULL,
  `last_name_normalized` varchar(512) DEFAULT NULL,
  `company_normalized` varchar(512) DEFAULT NULL,
  `owner_user_id` bigint DEFAULT NULL,
  `custom_fields` text,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `locale` varchar(5) DEFAULT NULL,
  `anonymized_at` datetime(6) DEFAULT NULL,
  `email_digest` varchar(64) DEFAULT NULL,
  `salutation` varchar(2) DEFAULT NULL,
  `sms_consent_at` datetime(6) DEFAULT NULL,
  `sms_consent_withdrawn_at` datetime(6) DEFAULT NULL,
  `job_title` text,
  `possible_duplicate_of_id` bigint DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visitors_on_public_id` (`public_id`),
  KEY `index_visitors_on_tenant_id` (`tenant_id`),
  KEY `index_visitors_on_owner_user_id` (`owner_user_id`),
  KEY `index_visitors_on_tenant_id_and_name_normalized` (`tenant_id`,`name_normalized`),
  KEY `index_visitors_on_tenant_id_and_owner_user_id` (`tenant_id`,`owner_user_id`),
  KEY `index_visitors_on_tenant_id_and_company_normalized` (`tenant_id`,`company_normalized`),
  KEY `index_visitors_on_tenant_id_and_last_name_normalized` (`tenant_id`,`last_name_normalized`),
  KEY `index_visitors_on_tenant_id_and_anonymized_at` (`tenant_id`,`anonymized_at`),
  KEY `index_visitors_on_tenant_id_and_email_digest` (`tenant_id`,`email_digest`),
  KEY `index_visitors_on_possible_duplicate_of_id` (`possible_duplicate_of_id`),
  CONSTRAINT `fk_rails_42442701e3` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_a0a2762f4c` FOREIGN KEY (`possible_duplicate_of_id`) REFERENCES `visitors` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_f2f12a5281` FOREIGN KEY (`owner_user_id`) REFERENCES `users` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `visits`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `visits` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `site_id` bigint NOT NULL,
  `host_user_id` bigint NOT NULL,
  `visitor_type_id` bigint NOT NULL,
  `scheduled_at` datetime(6) NOT NULL,
  `duration_min` int NOT NULL DEFAULT '60',
  `purpose` text,
  `status` varchar(16) NOT NULL DEFAULT 'expected',
  `recurrence` json DEFAULT NULL,
  `recurrence_parent_id` bigint DEFAULT NULL,
  `recurrence_at` datetime(6) DEFAULT NULL,
  `participants_count` int NOT NULL DEFAULT '1',
  `created_by_id` bigint DEFAULT NULL,
  `cancelled_at` datetime(6) DEFAULT NULL,
  `calendar_sequence` int NOT NULL DEFAULT '0',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `announce` tinyint(1) NOT NULL DEFAULT '0',
  `announcement_title` varchar(150) DEFAULT NULL,
  `announcement_audience` varchar(120) DEFAULT NULL,
  `intranet_names` tinyint(1) NOT NULL DEFAULT '0',
  `intranet_published_at` datetime(6) DEFAULT NULL,
  `approved_by_id` bigint DEFAULT NULL,
  `approval_decided_at` datetime(6) DEFAULT NULL,
  `invitation_locale` varchar(5) DEFAULT NULL,
  `anonymized_at` datetime(6) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_visits_on_public_id` (`public_id`),
  KEY `index_visits_on_tenant_id` (`tenant_id`),
  KEY `index_visits_on_site_id` (`site_id`),
  KEY `index_visits_on_host_user_id` (`host_user_id`),
  KEY `index_visits_on_visitor_type_id` (`visitor_type_id`),
  KEY `index_visits_on_recurrence_parent_id` (`recurrence_parent_id`),
  KEY `index_visits_on_created_by_id` (`created_by_id`),
  KEY `index_visits_on_tenant_id_and_scheduled_at` (`tenant_id`,`scheduled_at`),
  KEY `index_visits_on_tenant_id_and_status` (`tenant_id`,`status`),
  KEY `index_visits_on_site_id_and_scheduled_at` (`site_id`,`scheduled_at`),
  KEY `index_visits_on_tenant_id_and_announce_and_scheduled_at` (`tenant_id`,`announce`,`scheduled_at`),
  KEY `index_visits_on_approved_by_id` (`approved_by_id`),
  CONSTRAINT `fk_rails_205eed011f` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`),
  CONSTRAINT `fk_rails_2c9ba93fa2` FOREIGN KEY (`approved_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_3229f63a13` FOREIGN KEY (`created_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_4563950542` FOREIGN KEY (`recurrence_parent_id`) REFERENCES `visits` (`id`),
  CONSTRAINT `fk_rails_665cdc6646` FOREIGN KEY (`site_id`) REFERENCES `sites` (`id`),
  CONSTRAINT `fk_rails_92af8afa54` FOREIGN KEY (`host_user_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_990cf5b358` FOREIGN KEY (`visitor_type_id`) REFERENCES `visitor_types` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `watchlist_alerts`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `watchlist_alerts` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `watchlist_entry_id` bigint DEFAULT NULL,
  `visitor_id` bigint DEFAULT NULL,
  `visit_id` bigint DEFAULT NULL,
  `check_in_id` bigint DEFAULT NULL,
  `trigger` varchar(16) NOT NULL,
  `entry_kind` varchar(16) NOT NULL,
  `match_kind` varchar(16) NOT NULL,
  `score` decimal(4,3) NOT NULL,
  `state` varchar(16) NOT NULL DEFAULT 'open',
  `handled_by_id` bigint DEFAULT NULL,
  `handled_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `shared_source_tenant_id` bigint DEFAULT NULL,
  `shared_entry_digest` varchar(64) DEFAULT NULL,
  `matched_on` varchar(16) DEFAULT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_watchlist_alerts_on_public_id` (`public_id`),
  KEY `index_watchlist_alerts_on_tenant_id` (`tenant_id`),
  KEY `index_watchlist_alerts_on_watchlist_entry_id` (`watchlist_entry_id`),
  KEY `index_watchlist_alerts_on_visitor_id` (`visitor_id`),
  KEY `index_watchlist_alerts_on_visit_id` (`visit_id`),
  KEY `index_watchlist_alerts_on_check_in_id` (`check_in_id`),
  KEY `index_watchlist_alerts_on_handled_by_id` (`handled_by_id`),
  KEY `index_watchlist_alerts_on_tenant_id_and_state` (`tenant_id`,`state`),
  CONSTRAINT `fk_rails_1d54e5a3d7` FOREIGN KEY (`visitor_id`) REFERENCES `visitors` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_2f19db891d` FOREIGN KEY (`handled_by_id`) REFERENCES `users` (`id`),
  CONSTRAINT `fk_rails_3347762e0c` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_4858e79196` FOREIGN KEY (`visit_id`) REFERENCES `visits` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_75a157b75d` FOREIGN KEY (`watchlist_entry_id`) REFERENCES `watchlist_entries` (`id`) ON DELETE SET NULL,
  CONSTRAINT `fk_rails_ce438bc3e8` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `watchlist_entries`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `watchlist_entries` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `first_name` text,
  `last_name` text,
  `company` text,
  `name_normalized` varchar(512) DEFAULT NULL,
  `kind` varchar(16) NOT NULL,
  `reason` text,
  `reviewed_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_watchlist_entries_on_public_id` (`public_id`),
  KEY `index_watchlist_entries_on_tenant_id` (`tenant_id`),
  KEY `index_watchlist_entries_on_tenant_id_and_name_normalized` (`tenant_id`,`name_normalized`),
  CONSTRAINT `fk_rails_fc59f4975f` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `webhook_deliveries`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `webhook_deliveries` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `webhook_endpoint_id` bigint NOT NULL,
  `event` varchar(40) NOT NULL,
  `payload` json NOT NULL,
  `status` varchar(16) NOT NULL DEFAULT 'queued',
  `attempts` int NOT NULL DEFAULT '0',
  `last_error` varchar(80) DEFAULT NULL,
  `delivered_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_webhook_deliveries_on_public_id` (`public_id`),
  KEY `index_webhook_deliveries_on_tenant_id` (`tenant_id`),
  KEY `index_webhook_deliveries_on_webhook_endpoint_id` (`webhook_endpoint_id`),
  CONSTRAINT `fk_rails_392378d371` FOREIGN KEY (`webhook_endpoint_id`) REFERENCES `webhook_endpoints` (`id`),
  CONSTRAINT `fk_rails_7c0bbfdb0c` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `webhook_endpoints`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `webhook_endpoints` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `public_id` varchar(36) NOT NULL,
  `url` varchar(500) NOT NULL,
  `secret` text NOT NULL,
  `events` json NOT NULL,
  `active` tinyint(1) NOT NULL DEFAULT '1',
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  PRIMARY KEY (`id`),
  UNIQUE KEY `index_webhook_endpoints_on_public_id` (`public_id`),
  KEY `index_webhook_endpoints_on_tenant_id` (`tenant_id`),
  CONSTRAINT `fk_rails_8f26c71f58` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `wifi_credentials`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `wifi_credentials` (
  `id` bigint NOT NULL AUTO_INCREMENT,
  `tenant_id` bigint NOT NULL,
  `check_in_id` bigint NOT NULL,
  `external_id` varchar(255) DEFAULT NULL,
  `adapter` varchar(32) DEFAULT NULL,
  `ssid` varchar(255) NOT NULL,
  `username` varchar(255) NOT NULL,
  `password` text,
  `valid_from` datetime(6) NOT NULL,
  `valid_until` datetime(6) NOT NULL,
  `sent_at` datetime(6) DEFAULT NULL,
  `delivery` varchar(16) DEFAULT NULL,
  `revoked_at` datetime(6) DEFAULT NULL,
  `created_at` datetime(6) NOT NULL,
  `updated_at` datetime(6) NOT NULL,
  `auth` varchar(16) NOT NULL DEFAULT 'wpa',
  PRIMARY KEY (`id`),
  KEY `index_wifi_credentials_on_tenant_id` (`tenant_id`),
  KEY `index_wifi_credentials_on_check_in_id` (`check_in_id`),
  KEY `index_wifi_credentials_on_tenant_id_and_valid_until` (`tenant_id`,`valid_until`),
  CONSTRAINT `fk_rails_e46a078709` FOREIGN KEY (`check_in_id`) REFERENCES `check_ins` (`id`),
  CONSTRAINT `fk_rails_fbee05a376` FOREIGN KEY (`tenant_id`) REFERENCES `tenants` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

INSERT INTO `schema_migrations` (version) VALUES
('20261212100300'),
('20261212100200'),
('20261212100100'),
('20261212100000'),
('20261211140000'),
('20261208050000'),
('20261207160000'),
('20261203060000'),
('20261202235002'),
('20261202233004'),
('20261202233002'),
('20261202230003'),
('20261202213502'),
('20261202213003'),
('20261202201004'),
('20261202200004'),
('20261202193102'),
('20261202193002'),
('20261202190214'),
('20261202190114'),
('20261202190014'),
('20261202190000'),
('20261202183602'),
('20261202180003'),
('20261202180000'),
('20261202174002'),
('20261202110001'),
('20261202100501'),
('20261202100001'),
('20261128235000'),
('20261128230000'),
('20261128220000'),
('20261128210000'),
('20261128200000'),
('20261128140000'),
('20261128130000'),
('20261128120000'),
('20261128110000'),
('20261127210000'),
('20261127130000'),
('20261127090000'),
('20261127080000'),
('20261116230000'),
('20261116190000'),
('20261114300000'),
('20261114140000'),
('20261114100020'),
('20261114100012'),
('20261114100011'),
('20261114100010'),
('20261114100009'),
('20261114100008'),
('20261114100007'),
('20261114100006'),
('20261114100005'),
('20261114100004'),
('20261114100003'),
('20261114100002'),
('20261114100001'),
('20261114006710'),
('20261114006700'),
('20261114004000'),
('20261114000300'),
('20261114000200'),
('20261114000100'),
('20261113170000'),
('20261113160000'),
('20261113150000'),
('20261113140000'),
('20261113130000'),
('20261113120000'),
('20261113110000'),
('20261113100000'),
('20261113090000'),
('20261112220000'),
('20261112210000'),
('20261112200000'),
('20261102170000'),
('20261102100000'),
('20261024170000'),
('20261024160000'),
('20261024150000'),
('20261024140000'),
('20261024130000'),
('20261024120000'),
('20261024110000'),
('20261024100000'),
('20261024090000'),
('20261023200000'),
('20261023190000'),
('20261023180000'),
('20261023170000'),
('20261023160000'),
('20261023150000'),
('20261023140000'),
('20261023130000'),
('20261022220000'),
('20261022210000'),
('20261022200000'),
('20261022190000'),
('20261022180000'),
('20261022170000'),
('20261022160000'),
('20261022150100'),
('20261022150000'),
('20261021200022'),
('20261021200021'),
('20261021200020'),
('20261021200017'),
('20261021200016'),
('20261021200015'),
('20261021200014'),
('20261021200013'),
('20261021200012'),
('20261021200011'),
('20261021200010'),
('20261021200007'),
('20261021200006'),
('20261021200005'),
('20261021200004'),
('20261021200003'),
('20261021200002'),
('20261021200001');

