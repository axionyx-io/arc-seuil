# frozen_string_literal: true

module WalletPass
  # Lien « Enregistrer dans Google Wallet » (OPT-03) : JWT RS256 signé par le compte de service de l'émetteur, qui porte
  # un objet générique (entité, site, date et heure, QR d'arrivée). Aucun appel à Google depuis Arc Seuil : le
  # navigateur du visiteur ouvre https://pay.google.com/gp/v/save/<jwt>.
  class Google
    SAVE_URL = "https://pay.google.com/gp/v/save/"
    Config = Data.define(:issuer_id, :service_account, :key)

    def self.config
      issuer, account = %w[SEUIL_WALLET_GOOGLE_ISSUER_ID SEUIL_WALLET_GOOGLE_SERVICE_ACCOUNT].map { |name| ENV[name].presence }
      key = WalletPass.read_pem("SEUIL_WALLET_GOOGLE_KEY")
      return nil if [ issuer, account, key ].any?(&:nil?)

      Config.new(issuer_id: issuer, service_account: account, key: OpenSSL::PKey::RSA.new(key))
    end

    def initialize(visit_visitor, config: self.class.config)
      @visit_visitor = visit_visitor
      @config = config or raise ArgumentError, "Google Wallet non configuré"
    end

    def save_url = SAVE_URL + jwt

    def claims
      f = WalletPass.fields(@visit_visitor)
      language = I18n.locale.to_s
      text = ->(value) { { defaultValue: { language: language, value: value } } }
      object = { id: "#{@config.issuer_id}.#{WalletPass.serial(@visit_visitor)}", classId: "#{@config.issuer_id}.seuil_visit",
                 hexBackgroundColor: f[:color], cardTitle: text.call(f[:tenant]), header: text.call(f[:site]),
                 subheader: text.call(f[:when]), barcode: { type: "QR_CODE", value: f[:token] },
                 validTimeInterval: { end: { date: f[:expires_at].utc.iso8601 } } }
      { iss: @config.service_account, aud: "google", typ: "savetowallet", iat: Time.current.to_i, origins: [],
        payload: { genericObjects: [ object ] } }
    end

    def jwt
      segments = [ { alg: "RS256", typ: "JWT" }, claims ].map { |part| Base64.urlsafe_encode64(JSON.generate(part), padding: false) }
      signature = @config.key.sign(OpenSSL::Digest.new("SHA256"), segments.join("."))
      (segments + [ Base64.urlsafe_encode64(signature, padding: false) ]).join(".")
    end
  end
end
