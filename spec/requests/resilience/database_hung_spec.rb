# frozen_string_literal: true

require "rails_helper"
require "socket"

# Exigences couvertes : DISP-02 (résilience : base de données figée, attente de verrou)
# Une base qui accepte la connexion puis ne répond plus ne doit jamais bloquer un fil du serveur sans limite : la
# configuration de l'application (config/database.yml) borne la connexion et chaque lecture.
RSpec.describe "Résilience : base de données figée" do
  # Valeurs fixées par la spec (défauts du code sauf mention) : la CI, chargée, relève ses propres délais (compose.yaml).
  let(:db_env) do
    %w[SEUIL_DB_CONNECT_TIMEOUT SEUIL_DB_READ_TIMEOUT SEUIL_DB_WRITE_TIMEOUT SEUIL_DB_LOCK_WAIT_TIMEOUT SEUIL_DB_MIGRATION_TIMEOUT SEUIL_DB_JOBS_TIMEOUT]
  end

  it "les délais de connexion, de lecture et d'écriture sont configurés et bornés (défauts du code : 5 s, 30 s, 30 s)" do
    expect(primary_config.slice(:connect_timeout, :read_timeout, :write_timeout))
      .to eq(connect_timeout: 5, read_timeout: 30, write_timeout: 30)
  end

  it "les tâches db:* (migrations, schéma) prennent un délai long, le serveur garde 30 s (G5 e457334, LOW)" do
    expect(primary_config.slice(:read_timeout, :write_timeout)).to eq(read_timeout: 30, write_timeout: 30)
    allow(Rake.application).to receive(:top_level_tasks).and_return([ "db:migrate" ])
    expect(primary_config.slice(:read_timeout, :write_timeout)).to eq(read_timeout: 600, write_timeout: 600)
  end


  def primary_config(env = {})
    require "rake"
    env = db_env.index_with(nil).merge(env)
    saved = env.keys.index_with { |key| ENV.fetch(key, nil) }
    env.each { |key, value| ENV[key] = value }
    ActiveRecord::DatabaseConfigurations.new(Rails.application.config.database_configuration)
                                        .configs_for(env_name: Rails.env, name: "primary").configuration_hash
  ensure
    saved&.each { |key, value| ENV[key] = value }
  end

  it "l'attente d'un verrou est toujours plus courte que le délai de lecture (20 s < 30 s ; db:* 590 s < 600 s)" do
    expect(primary_config[:variables]).to include("innodb_lock_wait_timeout" => 20, "lock_wait_timeout" => 20)
    expect(primary_config("SEUIL_DB_LOCK_WAIT_TIMEOUT" => "50")[:variables]).to include("innodb_lock_wait_timeout" => 29)
    expect(primary_config("SEUIL_DB_READ_TIMEOUT" => "10")[:variables]).to include("innodb_lock_wait_timeout" => 9)
    allow(Rake.application).to receive(:top_level_tasks).and_return([ "db:migrate" ])
    expect(primary_config[:variables]).to include("innodb_lock_wait_timeout" => 590, "lock_wait_timeout" => 590)
    live = ActiveRecord::Base.connection_db_config.configuration_hash
    expect(ActiveRecord::Base.connection.select_value("SELECT @@SESSION.innodb_lock_wait_timeout").to_i)
      .to eq(live[:variables]["innodb_lock_wait_timeout"]).and be < live[:read_timeout]
  end

  # Intégration 9bf58cc (14/11 03h) : sous charge, un UPDATE attendait un verrou plus de 30 s ; la socket était coupée
  # par le client (Mysql2::Error::TimeoutError, connexion perdue). Désormais le serveur rend LockWaitTimeout avant.
  it "verrou tenu par une autre connexion : LockWaitTimeout lisible AVANT la coupure de lecture, connexion intacte" do
    base = primary_config("SEUIL_DB_READ_TIMEOUT" => "4", "SEUIL_DB_WRITE_TIMEOUT" => "4", "SEUIL_DB_LOCK_WAIT_TIMEOUT" => "1")
    expect(base[:variables]).to include("innodb_lock_wait_timeout" => 1)
    holder = ActiveRecord::ConnectionAdapters::Mysql2Adapter.new(base)
    waiter = ActiveRecord::ConnectionAdapters::Mysql2Adapter.new(base)
    slug = "verrou-#{SecureRandom.hex(4)}"
    holder.execute("INSERT INTO tenants (public_id, slug, name, locales, created_at, updated_at) " \
                   "VALUES (#{holder.quote(SecureRandom.uuid)}, #{holder.quote(slug)}, 'Verrou', '[\"fr\"]', NOW(), NOW())")
    holder.begin_db_transaction
    holder.execute("SELECT id FROM tenants WHERE slug = #{holder.quote(slug)} FOR UPDATE")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { waiter.execute("UPDATE tenants SET name = 'Attente' WHERE slug = #{waiter.quote(slug)}") }
      .to raise_error(ActiveRecord::LockWaitTimeout)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 4
    expect(waiter.select_value("SELECT 1")).to eq(1) # même connexion, toujours utilisable
  ensure
    holder&.rollback_db_transaction
    holder&.execute("DELETE FROM tenants WHERE slug = #{holder.quote(slug)}") if slug
    holder&.disconnect!
    waiter&.disconnect!
  end

  it "un serveur figé (accepte puis se tait) donne une erreur dans le délai, jamais une attente sans fin" do
    server = TCPServer.new("127.0.0.1", 0)
    sockets = []
    acceptor = Thread.new { loop { sockets << server.accept } }
    config = ActiveRecord::Base.connection_db_config.configuration_hash
                               .merge(host: "127.0.0.1", port: server.addr[1], connect_timeout: 1, read_timeout: 1, write_timeout: 1)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    expect { ActiveRecord::ConnectionAdapters::Mysql2Adapter.new_client(config) }.to raise_error(ActiveRecord::ActiveRecordError)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
  ensure
    acceptor&.kill
    sockets&.each(&:close)
    server&.close
  end

  # Revue d23dabe (LOW) : le processus des tâches (bin/jobs) prend 300 s ; le serveur web garde 30 s.
  it "donne 300 s au processus des tâches (purge, statistiques de la nuit), le verrou restant sous le délai de lecture" do
    program = $PROGRAM_NAME
    $PROGRAM_NAME = "bin/jobs"
    config = primary_config
    expect(config.slice(:read_timeout, :write_timeout)).to eq(read_timeout: 300, write_timeout: 300)
    expect(config[:variables]).to include("innodb_lock_wait_timeout" => 20)
  ensure
    $PROGRAM_NAME = program
  end
end
