# frozen_string_literal: true

require "zip"

module WalletPass
  # Pass Apple Wallet (.pkpass, OPT-03) : archive ZIP de pass.json, des icônes, de manifest.json (empreinte SHA-1 de
  # chaque fichier) et de signature (PKCS #7 détachée du manifeste, DER), signée par le certificat Pass Type ID et la
  # chaîne WWDR d'Apple. Le code-barres porte le jeton du QR d'arrivée.
  class Apple
    Config = Data.define(:pass_type_id, :team_id, :certificate, :key, :wwdr)

    def self.config
      values = %w[SEUIL_WALLET_APPLE_PASS_TYPE_ID SEUIL_WALLET_APPLE_TEAM_ID].map { |name| ENV[name].presence }
      cert, key, wwdr = %w[SEUIL_WALLET_APPLE_CERT SEUIL_WALLET_APPLE_KEY SEUIL_WALLET_APPLE_WWDR].map { |name| WalletPass.read_pem(name) }
      return nil if (values + [ cert, key, wwdr ]).any?(&:nil?)

      Config.new(pass_type_id: values[0], team_id: values[1], certificate: OpenSSL::X509::Certificate.new(cert),
                 key: OpenSSL::PKey.read(key, ENV["SEUIL_WALLET_APPLE_KEY_PASSWORD"].to_s), wwdr: OpenSSL::X509::Certificate.new(wwdr))
    end

    def initialize(visit_visitor, config: self.class.config)
      @visit_visitor = visit_visitor
      @config = config or raise ArgumentError, "Apple Wallet non configuré"
    end

    def filename = "visite.pkpass"

    def files
      @files ||= { "pass.json" => JSON.generate(pass_json), "icon.png" => icon(29), "icon@2x.png" => icon(58) }
    end

    def manifest = JSON.generate(files.transform_values { |content| Digest::SHA1.hexdigest(content) })

    def signature
      OpenSSL::PKCS7.sign(@config.certificate, @config.key, manifest, [ @config.wwdr ], OpenSSL::PKCS7::BINARY | OpenSSL::PKCS7::DETACHED).to_der
    end

    def render
      stream = Zip::OutputStream.write_buffer do |zip|
        files.merge("manifest.json" => manifest, "signature" => signature).each do |name, content|
          zip.put_next_entry(name)
          zip.write(content)
        end
      end
      stream.string
    end

    private

    def pass_json
      f = WalletPass.fields(@visit_visitor)
      { formatVersion: 1, passTypeIdentifier: @config.pass_type_id, teamIdentifier: @config.team_id,
        serialNumber: WalletPass.serial(@visit_visitor), organizationName: f[:tenant], description: I18n.t("wallet.description", tenant: f[:tenant]),
        relevantDate: f[:starts_at].iso8601, expirationDate: f[:expires_at].iso8601, sharingProhibited: true,
        backgroundColor: rgb(f[:color]), foregroundColor: rgb(f[:ink]), labelColor: rgb(f[:ink]),
        barcodes: [ { format: "PKBarcodeFormatQR", message: f[:token], messageEncoding: "iso-8859-1" } ],
        eventTicket: { primaryFields: [ { key: "site", label: I18n.t("wallet.site"), value: f[:site] } ],
                       secondaryFields: [ { key: "when", label: I18n.t("wallet.when"), value: f[:when] } ],
                       backFields: [ f[:address] && { key: "address", label: I18n.t("wallet.address"), value: f[:address] },
                                     { key: "help", label: I18n.t("wallet.help_label"), value: I18n.t("wallet.help") } ].compact } }
    end

    def rgb(hex)
      r, g, b = hex.to_s.delete("#").scan(/../).map { |pair| pair.to_i(16) }
      "rgb(#{r.to_i}, #{g.to_i}, #{b.to_i})"
    end

    def icon(side)
      r, g, b = WalletPass.fields(@visit_visitor)[:color].to_s.delete("#").scan(/../).map { |pair| pair.to_i(16) }
      Vips::Image.black(side, side).add([ r.to_i, g.to_i, b.to_i ]).cast(:uchar).pngsave_buffer
    end
  end
end
