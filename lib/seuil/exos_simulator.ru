# frozen_string_literal: true

# Simulateur Exos pour la démonstration (contrat SUPPOSÉ, config/exos_contract.yml) :
#   bundle exec rackup lib/seuil/exos_simulator.ru -p 3460
# puis EXOS_BASE_URL=http://localhost:3460 EXOS_API_KEY=sim-key EXOS_USERNAME=svc-seuil EXOS_PASSWORD=sim-password
# EXOS_SIMULATOR=true SEUIL_ACCESS_CONTROL_ADAPTER=exos. Les badges sont alors étiquetés « exos-simulator ».
require_relative "exos_simulator"

run Seuil::ExosSimulator.new(api_key: ENV.fetch("EXOS_SIM_API_KEY", "sim-key"))
