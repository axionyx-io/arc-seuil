# frozen_string_literal: true

require "openssl"

module ActiveStorage
  class Service
    # Chiffrement des fichiers côté application (SECU-01, ADR-0005), commun au disque (Community) et au stockage objet
    # S3 compatible (Cloud, PERF-06) : AES-256-GCM, IV aléatoire par fichier, étiquette d'authenticité, clé dérivée de
    # SEUIL_FILE_ENCRYPTION_KEY. Format : IV (12 octets) || texte chiffré || étiquette GCM (16 octets). L'hébergeur du
    # stockage ne voit jamais un fichier en clair.
    module FileEncryption
      IV_BYTES = 12
      TAG_BYTES = 16
      CIPHER = "aes-256-gcm"

      private

      def file_key!(key)
        raise ArgumentError, "SEUIL_FILE_ENCRYPTION_KEY manquante pour le stockage chiffré" if key.blank?

        OpenSSL::Digest::SHA256.digest(key)
      end

      # aad : donnée associée authentifiée (non chiffrée) ; le stockage objet y met la clé de l'objet, si bien qu'un objet
      # recopié sous la clé d'un autre ne se déchiffre pas (échange de deux fichiers détecté). Le disque n'en met pas : son
      # format reste celui des fichiers déjà écrits et des sauvegardes (ADR-0005).
      def encrypt(plaintext, aad: nil)
        cipher = OpenSSL::Cipher.new(CIPHER).encrypt
        cipher.key = @key
        iv = cipher.random_iv
        cipher.auth_data = aad if aad
        ciphertext = cipher.update(plaintext) + cipher.final
        iv + ciphertext + cipher.auth_tag(TAG_BYTES)
      end

      def decrypt(blob, aad: nil)
        raise ActiveStorage::IntegrityError, "fichier chiffré tronqué" if blob.bytesize < IV_BYTES + TAG_BYTES

        cipher = OpenSSL::Cipher.new(CIPHER).decrypt
        cipher.key = @key
        cipher.iv = blob.byteslice(0, IV_BYTES)
        cipher.auth_tag = blob.byteslice(-TAG_BYTES, TAG_BYTES)
        cipher.auth_data = aad if aad
        cipher.update(blob.byteslice(IV_BYTES, blob.bytesize - IV_BYTES - TAG_BYTES)) + cipher.final
      rescue OpenSSL::Cipher::CipherError
        raise ActiveStorage::IntegrityError, "fichier chiffré altéré ou clé incorrecte"
      end

      # Flux de lecture par tranches d'octets (et non caractère par caractère : un fichier de 5 Mo faisait 5 millions de
      # chaînes).
      def each_chunk(plaintext, size = 5.megabytes)
        (0...plaintext.bytesize).step(size) { |offset| yield plaintext.byteslice(offset, size) }
      end

      def verify_checksum!(key, plaintext, checksum)
        return if checksum.nil?
        return if OpenSSL::Digest::MD5.base64digest(plaintext) == checksum

        raise ActiveStorage::IntegrityError, "empreinte du fichier #{key} invalide"
      end
    end
  end
end
