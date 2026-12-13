# frozen_string_literal: true

require "json"
require "securerandom"
require "time"
require "yaml"

module Seuil
  # Simulateur de l'API REST de dormakaba Exos 9300, construit sur le MÊME contrat supposé que le connecteur
  # (config/exos_contract.yml, « verified: false ») : il prouve que le connecteur respecte ce contrat (authentification,
  # validations, erreurs, reprise), PAS qu'Exos réel se comporte ainsi. Application Rack sans état persistant :
  # tests (WebMock to_rack) et démonstration (`rackup lib/seuil/exos_simulator.ru -p 3460`, EXOS_SIMULATOR=true).
  class ExosSimulator
    State = Struct.new(:persons, :tokens, :media, :sessions, :faults, :requests, keyword_init: true)

    attr_reader :state

    def initialize(api_key: "sim-key", username: "svc-seuil", password: "sim-password", tenant_id: "1",
                   contract: YAML.safe_load_file(File.expand_path("../../config/exos_contract.yml", __dir__)))
      @api_key = api_key
      @credentials = { "username" => username, "password" => password, "tenantId" => tenant_id.to_s }
      @contract = contract
      @lock = Mutex.new
      @state = State.new(persons: {}, tokens: {}, media: {}, sessions: {}, faults: [], requests: [])
      @routes = build_routes
    end

    # Les `times` prochaines requêtes répondent `status` (500, 503, 429…), pour éprouver la file de reprise.
    def fail_next!(status, times: 1)
      @lock.synchronize { @state.faults.concat([ status ] * times) }
    end

    # Toutes les sessions expirent : la prochaine requête répond 401, le connecteur doit se reconnecter.
    def expire_sessions!
      @lock.synchronize { @state.sessions.clear }
    end

    def call(env)
      method = env["REQUEST_METHOD"]
      path = env["PATH_INFO"]
      body = read_json(env)
      @lock.synchronize do
        @state.requests << [ method, path ]
        fault = @state.faults.shift
        next json(fault, error: "simulated fault") if fault
        next json(401, error: "invalid api key") unless env["HTTP_#{api_key_header}"] == @api_key

        route, params = match(method, path)
        next json(404, error: "not found") unless route
        next json(401, error: "invalid session") unless route == :login || authenticated?(env)

        send(route, params, body)
      end
    rescue JSON::ParserError
      json(400, error: "invalid json")
    end

    private

    def api_key_header
      @contract.dig("auth", "api_key_header").upcase.tr("-", "_")
    end

    def build_routes
      {
        login: @contract.dig("auth", "login"), health: @contract["health"],
        create_person: @contract.dig("persons", "create"),
        issue_medium: @contract.dig("media", "issue"), revoke_medium: @contract.dig("media", "revoke"),
        show_medium: @contract.dig("media", "show")
      }.transform_values do |endpoint|
        pattern = Regexp.new("\\A#{Regexp.escape(endpoint['path']).gsub(/%\\\{(\w+)\\\}/, '(?<\1>[^/]+)')}\\z")
        [ endpoint["method"], pattern ]
      end
    end

    def match(method, path)
      @routes.each do |name, (verb, pattern)|
        next unless verb == method

        found = pattern.match(path)
        return [ name, found.named_captures ] if found
      end
      nil
    end

    def authenticated?(env)
      token = env["HTTP_AUTHORIZATION"].to_s.delete_prefix("Bearer ")
      @state.sessions.key?(token)
    end

    def login(_params, body)
      return json(401, error: "invalid credentials") unless body.slice(*@credentials.keys).transform_values(&:to_s) == @credentials

      token = SecureRandom.hex(16)
      @state.sessions[token] = Time.now
      json(200, @contract.dig("auth", "token_field") => token)
    end

    def health(_params, _body) = json(200, status: "ok")

    def create_person(_params, body)
      fields = @contract.dig("persons", "fields")
      first, last = body[fields["first_name"]], body[fields["last_name"]]
      return json(422, error: "firstName and lastName required") unless first.is_a?(String) && last.is_a?(String) && !last.strip.empty?

      id = "P#{SecureRandom.hex(4)}"
      @state.persons[id] = { person_type: body[fields["person_type"]], company: body[fields["company"]] }
      json(201, @contract.dig("persons", "id_field") => id)
    end

    def issue_medium(params, body)
      fields = @contract.dig("media", "fields")
      return json(404, error: "unknown person") unless @state.persons.key?(params["person_id"])

      valid_to = Time.iso8601(body[fields["valid_to"]].to_s)
      return json(422, error: "validTo in the past") if valid_to <= Time.now
      return json(422, error: "profile required") if body[fields["profile"]].to_s.strip.empty?

      id = "T#{SecureRandom.hex(4)}"
      @state.media[id] = { person: params["person_id"], profile: body[fields["profile"]], valid_to: valid_to, status: "Active" }
      json(201, medium_json(id))
    rescue ArgumentError
      json(422, error: "validTo must be ISO 8601")
    end

    def revoke_medium(params, _body)
      medium = @state.media[params["token_id"]]
      return json(404, error: "unknown access token") unless medium

      medium[:status] = "Revoked"
      [ 204, {}, [] ]
    end

    def show_medium(params, _body)
      @state.media.key?(params["token_id"]) ? json(200, medium_json(params["token_id"])) : json(404, error: "unknown access token")
    end

    def medium_json(id)
      medium = @state.media.fetch(id)
      { @contract.dig("media", "id_field") => id, @contract.dig("media", "status_field") => medium[:status],
        @contract.dig("media", "fields", "valid_to") => medium[:valid_to].utc.iso8601 }
    end

    def read_json(env)
      raw = env["rack.input"]&.read.to_s
      env["rack.input"]&.rewind
      raw.empty? ? {} : JSON.parse(raw)
    end

    def json(status, payload)
      [ status, { "content-type" => "application/json" }, [ JSON.generate(payload) ] ]
    end
  end
end
