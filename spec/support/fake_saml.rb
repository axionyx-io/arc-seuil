# frozen_string_literal: true

require "onelogin/ruby-saml"

# Fournisseur SAML 2.0 simulé (INT-09) : certificat auto-signé, assertions signées (XML-DSig RSA-SHA256 par le code de
# ruby-saml), réponses forgeables (sans signature, autre clé, contenu modifié après signature, deux assertions, autre
# audience, horloge, réponse non sollicitée). Sert les request specs et la spec système.
module FakeSaml
  class Idp
    NS_P = "urn:oasis:names:tc:SAML:2.0:protocol"
    NS_A = "urn:oasis:names:tc:SAML:2.0:assertion"
    GROUPS = "http://schemas.microsoft.com/ws/2008/06/identity/claims/groups"
    LOGIN = "http://schemas.xmlsoap.org/ws/2005/05/identity/claims/name"

    attr_reader :entity_id, :key, :certificate

    def initialize(name: "acme")
      @entity_id = "https://sts.#{name}-idp.example/#{SecureRandom.uuid}/"
      @key = OpenSSL::PKey::RSA.generate(2048)
      @certificate = self.class.certificate_for(@key, "CN=#{name}-idp.example")
    end

    def self.certificate_for(key, subject, not_after: 1.year.from_now)
      cert = OpenSSL::X509::Certificate.new
      cert.version = 2
      cert.serial = SecureRandom.random_number(2**64)
      cert.subject = cert.issuer = OpenSSL::X509::Name.parse(subject)
      cert.public_key = key.public_key
      cert.not_before = 1.day.ago
      cert.not_after = not_after
      cert.sign(key, OpenSSL::Digest.new("SHA256"))
      cert
    end

    def sso_url = "https://login.#{URI(entity_id).host.split('.', 2).last}/saml2"

    def pem = certificate.to_pem

    # Demande reçue par le navigateur (liaison HTTP-Redirect) → identifiant, RelayState, adresse de retour.
    def read_request(location)
      query = Rack::Utils.parse_query(URI(location).query)
      xml = Zlib::Inflate.new(-Zlib::MAX_WBITS).inflate(Base64.decode64(query.fetch("SAMLRequest")))
      doc = REXML::Document.new(xml)
      root = doc.root
      { id: root.attributes["ID"], acs: root.attributes["AssertionConsumerServiceURL"], relay_state: query["RelayState"],
        issuer: REXML::XPath.first(doc, "//saml:Issuer", "saml" => NS_A)&.text }
    end

    # Réponse SAML encodée (base64) pour une demande ; options pour forger.
    def response_for(request, name_id: "persistent-#{SecureRandom.hex(4)}", login: "bea.keller@acme.example", groups: [],
                     audience: request[:issuer], in_response_to: request[:id], not_on_or_after: 5.minutes.from_now,
                     sign_with: key, signed: true, tamper: nil, duplicate_assertion: false, attributes: {}, sha1: false,
                     name_id_format: "urn:oasis:names:tc:SAML:2.0:nameid-format:persistent")
      assertion = assertion_xml(name_id: name_id, login: login, groups: groups, audience: audience, acs: request[:acs],
                                in_response_to: in_response_to, not_on_or_after: not_on_or_after, attributes: attributes,
                                name_id_format: name_id_format)
      signed_assertion = signed ? sign(assertion, sign_with, sha1: sha1) : assertion
      signed_assertion = tamper.call(signed_assertion) if tamper
      extra = duplicate_assertion ? assertion_xml(name_id: "intrus", login: "intrus@acme.example", groups: [ "grp-admin" ], audience: audience,
                                                  acs: request[:acs], in_response_to: in_response_to, not_on_or_after: not_on_or_after,
                                                  attributes: {}) : ""
      xml = <<~XML.gsub("\n", " ").gsub(/>\s+</, "><").strip
        <samlp:Response xmlns:samlp="#{NS_P}" xmlns:saml="#{NS_A}" ID="_#{SecureRandom.hex(16)}" Version="2.0"
        IssueInstant="#{Time.current.utc.iso8601}" Destination="#{request[:acs]}"#{in_response_to ? %( InResponseTo="#{in_response_to}") : ""}>
        <saml:Issuer>#{entity_id}</saml:Issuer><samlp:Status><samlp:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/></samlp:Status>
        SIGNED_ASSERTION</samlp:Response>
      XML
      # L'assertion signée est insérée telle quelle (aucun espace retouché après la signature).
      Base64.strict_encode64(xml.sub(/\s*SIGNED_ASSERTION/, "#{extra}#{signed_assertion}"))
    end

    private

    def assertion_xml(name_id:, login:, groups:, audience:, acs:, in_response_to:, not_on_or_after:, attributes:,
                      name_id_format: "urn:oasis:names:tc:SAML:2.0:nameid-format:persistent")
      now = Time.current.utc
      attrs = { LOGIN => [ login ], GROUPS => groups }.merge(attributes).filter_map do |name, values|
        next if Array(values).empty?

        %(<saml:Attribute Name="#{name}">#{Array(values).map { |v| "<saml:AttributeValue>#{ERB::Util.h(v)}</saml:AttributeValue>" }.join}</saml:Attribute>)
      end.join
      confirmation = %(<saml:SubjectConfirmationData #{in_response_to ? %(InResponseTo="#{in_response_to}" ) : ""}) +
                     %(NotOnOrAfter="#{not_on_or_after.utc.iso8601}" Recipient="#{acs}"/>)
      <<~XML.gsub("\n", " ").gsub(/>\s+</, "><").strip
        <saml:Assertion xmlns:saml="#{NS_A}" xmlns:samlp="#{NS_P}" ID="_a#{SecureRandom.hex(16)}" Version="2.0" IssueInstant="#{now.iso8601}">
        <saml:Issuer>#{entity_id}</saml:Issuer>
        <saml:Subject><saml:NameID Format="#{name_id_format}">#{ERB::Util.h(name_id)}</saml:NameID>
        <saml:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer">#{confirmation}</saml:SubjectConfirmation></saml:Subject>
        <saml:Conditions NotBefore="#{(now - 60).iso8601}" NotOnOrAfter="#{not_on_or_after.utc.iso8601}">
        <saml:AudienceRestriction><saml:Audience>#{audience}</saml:Audience></saml:AudienceRestriction></saml:Conditions>
        <saml:AuthnStatement AuthnInstant="#{now.iso8601}" SessionIndex="_s#{SecureRandom.hex(8)}"><saml:AuthnContext>
        <saml:AuthnContextClassRef>urn:oasis:names:tc:SAML:2.0:ac:classes:PasswordProtectedTransport</saml:AuthnContextClassRef>
        </saml:AuthnContext></saml:AuthnStatement>
        <saml:AttributeStatement>#{attrs}</saml:AttributeStatement></saml:Assertion>
      XML
    end

    def sign(assertion, signing_key, sha1: false)
      doc = XMLSecurity::Document.new(assertion)
      methods = sha1 ? [ XMLSecurity::Document::RSA_SHA1, XMLSecurity::Document::SHA1 ] : [ XMLSecurity::Document::RSA_SHA256, XMLSecurity::Document::SHA256 ]
      doc.sign_document(signing_key, certificate, *methods)
      out = +""
      REXML::Formatters::Default.new.write(doc.root, out)
      out
    end
  end

  def configure_saml!(tenant, idp, domains: [ "acme.example" ])
    ActsAsTenant.with_tenant(tenant) do
      provider = SsoProvider.create!(protocol: "saml", enabled: true, saml_idp_entity_id: idp.entity_id, saml_idp_sso_url: idp.sso_url,
                                     saml_idp_certificate: idp.pem)
      domains.each { |domain| provider.domains.create!(domain: domain, verified_at: Time.current, verified_by: "operator") }
      provider
    end
  end
end

RSpec.configure do |config|
  config.include FakeSaml
end
