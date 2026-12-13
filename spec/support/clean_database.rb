# frozen_string_literal: true

# La suite démarre sur une base vide, quoi qu'il arrive (rejeu de fb4a058 sur une installation neuve : des seeds
# présentes dans seuil_test faisaient échouer 340 exemples). Avant le premier exemple, chaque table de la base
# principale doit être vide ; sinon le schéma est rechargé par `db:test:prepare` (compte de migration, base purgée
# puis recréée), et la suite s'arrête si la base n'est toujours pas vide.
module CleanDatabase
  IGNORED = %w[schema_migrations ar_internal_metadata].freeze

  module_function

  def dirty_tables
    connection = ActiveRecord::Base.connection
    (connection.tables - IGNORED).select { |table| connection.select_value("SELECT 1 FROM #{connection.quote_table_name(table)} LIMIT 1") }
  end

  def ensure!
    dirty = dirty_tables
    return if dirty.empty?

    warn "Base de test non vide (#{dirty.first(5).join(', ')}…) : rechargement du schéma (db:test:prepare)"
    ActiveRecord::Base.connection_handler.clear_all_connections!(:all)
    system({ "RAILS_ENV" => "test" }, "bin/rails", "db:test:prepare", exception: true)
    dirty = dirty_tables
    abort "Base de test toujours non vide après rechargement : #{dirty.join(', ')}" if dirty.any?
  end
end

RSpec.configure do |config|
  config.before(:suite) { CleanDatabase.ensure! }
end
