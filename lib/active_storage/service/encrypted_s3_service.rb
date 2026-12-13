# frozen_string_literal: true

require "active_storage/service/s3_service"
require_relative "file_encryption"

module ActiveStorage
  class Service
    # Stockage objet S3 compatible chiffré (PERF-06, ADR-0005) : plusieurs conteneurs web et workers partagent les
    # fichiers sans disque commun. Deux couches :
    # - côté application (FileEncryption, comme EncryptedDisk) : chaque fichier est chiffré AVANT l'envoi, la clé reste
    #   dans l'application ; le fournisseur (Suisse ou UE, RGPD-06) ne détient que du chiffré ;
    # - côté serveur : chaque envoi demande en plus le chiffrement au repos du fournisseur (SSE-S3, « AES256 »), sauf
    #   réglage contraire dans storage.yml (`upload:`).
    # Téléversement direct et composition désactivés (ils écriraient en clair) ; jamais d'URL publique ni présignée
    # servie aux navigateurs : l'application lit, déchiffre et sert, comme avec le disque.
    class EncryptedS3Service < S3Service
      include FileEncryption

      SERVER_SIDE_ENCRYPTION = "AES256"

      def initialize(bucket:, upload: {}, public: false, key: ENV["SEUIL_FILE_ENCRYPTION_KEY"], **options)
        @key = file_key!(key)
        raise ArgumentError, "stockage chiffré : jamais public" if public

        upload = { server_side_encryption: SERVER_SIDE_ENCRYPTION }.merge(upload.to_h.symbolize_keys)
        super(bucket: bucket, upload: upload, public: false, **options)
      end

      def upload(key, io, checksum: nil, **)
        plaintext = io.read
        verify_checksum!(key, plaintext, checksum)
        ciphertext = encrypt(plaintext, aad: aad_for(key))
        # Pas de Content-MD5 : combiné au chiffrement au repos, des stockages compatibles le comparent à l'octet chiffré
        # chez eux et refusent l'envoi (BadDigest, recette PERF-06 sur SeaweedFS). Intégrité du transfert : somme CRC32
        # du SDK ; au repos : étiquette GCM, vérifiée à chaque lecture (decrypt).
        super(key, StringIO.new(ciphertext), checksum: nil, content_type: "application/octet-stream")
      end

      def download(key, &block)
        plaintext = decrypt(super(key, &nil).b, aad: aad_for(key)) # super sans bloc : l'objet entier
        return plaintext unless block

        each_chunk(plaintext) { |chunk| yield chunk }
      end

      def download_chunk(key, range)
        decrypt(object_for(key).get.body.read.b, aad: aad_for(key))[range] || ""
      rescue Aws::S3::Errors::NoSuchKey
        raise ActiveStorage::FileNotFoundError
      end

      def url_for_direct_upload(*)
        raise NotImplementedError, "téléversement direct désactivé sur le stockage chiffré"
      end

      def compose(*)
        raise NotImplementedError, "composition non supportée sur le stockage chiffré"
      end

      private

      # Donnée associée du chiffrement : la clé de l'objet (un objet recopié sous une autre clé ne se déchiffre pas).
      def aad_for(key) = "seuil-blob:#{key}"

      # Une URL vers l'objet donnerait le chiffré : l'application sert toujours elle-même les fichiers.
      def private_url(*) = raise(NotImplementedError, "URL directe refusée sur le stockage chiffré")
      def public_url(*) = raise(NotImplementedError, "URL directe refusée sur le stockage chiffré")
    end
  end
end
