# frozen_string_literal: true

# Lot du 11/12 : bin/community-backup et bin/community-restore suivent COMPOSE_FILE comme Compose. Le
# conteneur de test en exporte un (pile de DÉVELOPPEMENT : compose.yaml:compose.override.yaml…) : les specs de spec/bin
# le retirent, chaque exemple qui en a besoin le pose lui-même.
RSpec.configure do |config|
  config.around(:each, file_path: %r{spec/bin/}) do |example|
    saved = ENV.delete("COMPOSE_FILE")
    example.run
  ensure
    ENV["COMPOSE_FILE"] = saved if saved
  end
end
