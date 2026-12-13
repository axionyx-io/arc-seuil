# frozen_string_literal: true

require "openssl"
require "socket"
require "json"

# Serveur HTTPS LOCAL qui reproduit le contrat documenté de l'API arc-notifications d'Axionyx (POST …/send)
# pour exercer le chemin RÉEL du relais (Net::HTTP par Seuil::Http, TLS vérifié, en-têtes, corps JSON, codes), là où
# WebMock remplace la pile réseau. Contrat reproduit :
# - POST <base>/send seulement (sinon 404) ; Content-Type application/json ;
# - authentification : X-Api-Key (clé client) ou X-Arc-Notifications-Token (jeton de service) ; absente ou fausse → 401
#   {"detail": …} ; clé « free » : canal e-mail SEUL, tout autre canal → 403 ;
# - corps : channel, to (liste non vide), subject (e-mail), body ; manquant → 422 ;
# - X-Idempotency-Key : même clé dans les 24 h → 200, même message_id, "deduplicated": true, rien de renvoyé ; une clé
#   non ASCII → HTTP 200 MAIS "status": "failed" (comportement réel relevé le 10/11 : l'en-tête part chez le fournisseur) ;
# - quota de la clé épuisé → 402 ;
# - succès : 200 {"message_id", "status": "sent", "channel": "email", "accepted_recipients", "rejected_recipients": [],
#   "errors": [], "deduplicated": false}.
# Certificat auto-signé généré à la volée (127.0.0.1) : le magasin de confiance par défaut de Net::HTTP est remplacé PENDANT
# l'exemple seulement (with_trusted_store), jamais la vérification coupée.
class FakeArcNotificationsServer
  Request = Struct.new(:method, :path, :headers, :body, keyword_init: true)

  attr_reader :requests, :sent, :port
  attr_accessor :quota, :delay, :api_key, :token

  def initialize(api_key: "ank_free_cle_de_test", token: nil, quota: 1000)
    @api_key = api_key
    @token = token
    @quota = quota
    @delay = 0
    @requests = []
    @sent = []
    @idempotency = {}
    @mutex = Mutex.new
    @key = OpenSSL::PKey::RSA.new(2048)
    @cert = self_signed(@key)
  end

  def base_url = "https://127.0.0.1:#{port}/api/arc-notifications"

  def start
    @tcp = TCPServer.new("127.0.0.1", 0)
    @port = @tcp.addr[1]
    context = OpenSSL::SSL::SSLContext.new
    context.cert = @cert
    context.key = @key
    @ssl = OpenSSL::SSL::SSLServer.new(@tcp, context)
    @thread = Thread.new { serve }
    self
  end

  def stop
    @thread&.kill
    @ssl&.close
    @tcp&.close
  rescue IOError
    nil
  end

  # Magasin de confiance de Net::HTTP (SSLContext::DEFAULT_CERT_STORE) avec ce certificat EN PLUS, le temps du bloc.
  def trusted_store
    store = OpenSSL::X509::Store.new
    store.set_default_paths
    store.add_cert(@cert)
    store
  end

  private

  def self_signed(key)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = SecureRandom.random_number(2**64)
    cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=127.0.0.1")
    cert.public_key = key.public_key
    cert.not_before = Time.now - 60
    cert.not_after = Time.now + 3600
    extensions = OpenSSL::X509::ExtensionFactory.new(cert, cert)
    cert.add_extension(extensions.create_extension("basicConstraints", "CA:TRUE", true))
    cert.add_extension(extensions.create_extension("subjectAltName", "IP:127.0.0.1", false))
    cert.sign(key, OpenSSL::Digest.new("SHA256"))
    cert
  end

  def serve
    loop do
      socket = begin
        @ssl.accept
      rescue OpenSSL::SSL::SSLError, Errno::ECONNRESET, EOFError
        next # client qui refuse le certificat : on attend le suivant
      end
      handle(socket)
    rescue IOError, Errno::EBADF
      break
    end
  end

  def handle(socket)
    line = socket.gets.to_s
    method, path, = line.split
    headers = {}
    while (header = socket.gets) && header != "\r\n"
      name, value = header.split(":", 2)
      headers[name.strip.downcase] = value.to_s.strip
    end
    body = socket.read(headers["content-length"].to_i).to_s
    request = Request.new(method: method, path: path, headers: headers, body: body)
    @mutex.synchronize { @requests << request }
    sleep delay if delay.positive?
    status, payload = respond(request)
    json = payload.to_json
    socket.write("HTTP/1.1 #{status} X\r\nContent-Type: application/json\r\nContent-Length: #{json.bytesize}\r\nConnection: close\r\n\r\n#{json}")
  rescue IOError, Errno::EPIPE, Errno::ECONNRESET
    nil
  ensure
    socket&.close
  end

  def respond(request)
    return [ 404, { detail: "not found" } ] unless request.method == "POST" && request.path == "/api/arc-notifications/send"

    client_key = request.headers["x-api-key"]
    service = request.headers["x-arc-notifications-token"]
    authenticated = (client_key.present? && client_key == api_key) || (service.present? && token.present? && service == token)
    return [ 401, { detail: "invalid credentials" } ] unless authenticated

    data = JSON.parse(request.body) rescue nil # rubocop:disable Style/RescueModifier
    return [ 422, { detail: "invalid json" } ] unless data.is_a?(Hash)
    return [ 403, { detail: "channel not allowed for this plan" } ] if client_key.present? && data["channel"] != "email"
    return [ 422, { detail: "to, subject and body required" } ] if Array(data["to"]).empty? || data["body"].blank? || data["subject"].blank?

    key = request.headers["x-idempotency-key"]
    return [ 200, { message_id: nil, status: "failed", channel: "email", errors: [ "ascii codec" ] } ] if key && !key.ascii_only?

    @mutex.synchronize do
      if key && @idempotency[key]
        next [ 200, @idempotency[key].merge(deduplicated: true) ]
      end
      next [ 402, { detail: "quota exceeded" } ] if sent.size >= quota

      sent << data
      answer = { message_id: "m-#{sent.size}", status: "sent", channel: "email", accepted_recipients: data["to"], rejected_recipients: [],
                 errors: [], deduplicated: false }
      @idempotency[key] = answer if key
      [ 200, answer ]
    end
  end
end
