# frozen_string_literal: true

# Jetons secrets stockés en empreinte SHA-256 (jamais en clair ni réversibles) : kiosque, API, sessions.
module TokenDigestable
  extend ActiveSupport::Concern

  TOKEN_BYTES = 32

  class_methods do
    def generate_token
      SecureRandom.urlsafe_base64(TOKEN_BYTES)
    end

    def digest_token(token)
      Digest::SHA256.hexdigest(token.to_s)
    end

    def find_by_token(column, token)
      return nil if token.blank?

      find_by(column => digest_token(token))
    end
  end
end
