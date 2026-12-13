# frozen_string_literal: true

# Specs système temps réel (`:realtime`) : Action Cable sur Solid Cable réel (base « cable » de test), comme en
# production, au lieu de l'adaptateur `test` des specs de canal (plan du lot 2, §4.2).
module RealtimeCable
  CONFIG = { "adapter" => "solid_cable", "connects_to" => { "database" => { "writing" => "cable" } },
             "polling_interval" => "0.05.seconds", "message_retention" => "1.hour" }.freeze

  module_function

  def enable!
    @connected ||= SolidCable::Record.connects_to(database: { writing: :cable }) && true
    switch!(CONFIG)
  end

  def switch!(config)
    server = ActionCable.server
    server.restart
    server.config.cable = config
  end
end

RSpec.configure do |config|
  config.around(:each, :realtime) do |example|
    original = ActionCable.server.config.cable
    RealtimeCable.enable!
    example.run
  ensure
    RealtimeCable.switch!(original)
  end
end
