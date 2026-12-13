# frozen_string_literal: true

# Mot de passe du compte de migration hors de la ligne de commande de mysql et mysqldump (V2-21, SECU-05) : voir
# lib/seuil/mysql_cli_password.rb. Chargé avec les tâches rake (bin/rails db:prepare, db:schema:load, db:schema:dump…),
# jamais par le serveur web ni les tâches de fond, qui n'appellent ni structure_load ni structure_dump (revue de code 14h22,
# Axionyx 15h22). Tous ces appels passent par bin/rails dans un sous-processus : bin/seuil-boot:48,
# lib/seuil/installer/runner.rb:65 (Process.spawn, l.128), bin/community-restore:193-201, bin/restore:244-251,
# bin/restore-check:128, bin/setup:45-46, spec/support/clean_database.rb:22 et maintain_test_schema!
# (spec/rails_helper.rb:15 → ActiveRecord::Migration.load_schema!, system("bin/rails db:test:prepare")).
require "seuil/mysql_cli_password"
Seuil::MysqlCliPassword.install!
