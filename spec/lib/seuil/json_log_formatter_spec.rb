# frozen_string_literal: true

require "rails_helper"
require "seuil/json_log_formatter"

RSpec.describe Seuil::JsonLogFormatter do
  let(:io) { StringIO.new }
  let(:logger) { ActiveSupport::TaggedLogging.logger(io, formatter: described_class.new) }

  it "émet une ligne JSON par événement avec niveau, horodatage UTC et identifiant de requête (ADR-0017)" do
    logger.tagged("req-42") { logger.info("kiosque activé public_id=abc") }
    line = JSON.parse(io.string.lines.last)
    expect(line).to include("level" => "INFO", "request_id" => "req-42", "message" => "kiosque activé public_id=abc")
    expect(line["time"]).to match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\z/)
  end

  it "sérialise les hachages en champs et les exceptions avec une trace courte" do
    logger.warn(event: "job.retry", attempts: 2)
    logger.error(RuntimeError.new("boom"))
    lines = io.string.lines.map { |l| JSON.parse(l) }
    expect(lines[0]).to include("event" => "job.retry", "attempts" => 2, "level" => "WARN")
    expect(lines[1]["message"]).to eq("RuntimeError: boom")
  end

  it "filtre les paramètres personnels des journaux de requête" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter("session" => { "login" => "a.martin", "password" => "x" }, "visitor" => { "first_name" => "Anne", "company" => "Globex" }, "site" => "Hall")
    expect(filtered["session"]).to eq("login" => "[FILTERED]", "password" => "[FILTERED]")
    expect(filtered["visitor"]).to eq("first_name" => "[FILTERED]", "company" => "[FILTERED]")
    expect(filtered["site"]).to eq("Hall")
  end
end
