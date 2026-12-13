# frozen_string_literal: true

require "net/http"

# Client HTTP d'une tablette pour PERF-01/03 (spec/perf/load_spec.rb) : garde son cookie d'appareil, mesure chaque
# requête, relève toute erreur ou toute réponse qui cite l'autre entité. Sert aux specs :perf seulement.
class PerfTabletClient
  attr_reader :samples, :errors, :leaks, :trace

  def initialize(base, forbidden)
    @base = URI(base)
    @forbidden = forbidden
    @cookie = nil
    @samples = []
    @errors = []
    @leaks = []
    @trace = []
  end

  def request(method, path, params = nil, headers: {})
    req = build(method, path, params, headers)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    response = Net::HTTP.new(@base.host, @base.port).request(req)
    @samples << ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
    @trace << [ started.round(2), method, path.split("?").first, @samples.last ]
    cookie = response.get_fields("Set-Cookie")&.find { |c| c.start_with?("seuil_kiosk_device=") }
    @cookie = cookie.split(";").first if cookie
    @errors << "#{response.code} #{path}" unless response.code.to_i < 400
    @leaks << path if @forbidden.any? { |marker| response.body.to_s.include?(marker) }
    response
  end

  # Fin de la chauffe : la mesure ne porte que sur le régime établi (premières requêtes de chaque chemin exclues).
  def start_measuring!
    @samples.clear
    @trace.clear
  end

  private

  def build(method, path, params, headers)
    req = method == :get ? Net::HTTP::Get.new(path) : Net::HTTP::Post.new(path)
    req["Accept"] = "application/json"
    req["Cookie"] = @cookie if @cookie
    headers.each { |k, v| req[k] = v }
    if params
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(params)
    end
    req
  end
end
