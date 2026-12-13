# frozen_string_literal: true

require "active_storage/service/disk_service"
require "openssl"
require_relative "file_encryption"

module ActiveStorage
  class Service
    # Stockage disque chiffré (SECU-01, ADR-0005) : chaque fichier (photo, signature, document) est
    # chiffré en AES-256-GCM avec une clé dérivée de SEUIL_FILE_ENCRYPTION_KEY avant d'être écrit.
    # Format sur disque : IV (12 octets) || texte chiffré || étiquette GCM (16 octets).
    # Les fichiers restent petits (≤ 5 Mo, VIS-13) : le déchiffrement se fait en mémoire.
    class EncryptedDiskService < DiskService
      include FileEncryption

      def initialize(root:, public: false, key: ENV["SEUIL_FILE_ENCRYPTION_KEY"], **options)
        @key = file_key!(key)
        super(root: root, public: public, **options)
      end

      def upload(key, io, checksum: nil, **)
        instrument :upload, key: key, checksum: checksum do
          plaintext = io.read
          verify_checksum!(key, plaintext, checksum)
          IO.copy_stream(StringIO.new(encrypt(plaintext)), make_path_for(key))
        end
      end

      def download(key, &block)
        if block
          instrument :streaming_download, key: key do
            plaintext = decrypt_file(key)
            each_chunk(plaintext) { |chunk| yield chunk }
          end
        else
          instrument :download, key: key do
            decrypt_file(key)
          end
        end
      end

      def download_chunk(key, range)
        instrument :download_chunk, key: key, range: range do
          decrypt_file(key)[range] || ""
        end
      end

      # Les téléversements directs depuis le navigateur écriraient en clair : désactivés.
      def url_for_direct_upload(*)
        raise NotImplementedError, "téléversement direct désactivé sur le stockage chiffré"
      end

      def compose(*)
        raise NotImplementedError, "composition non supportée sur le stockage chiffré"
      end

      private

      def decrypt_file(key)
        decrypt(File.binread(path_for(key)))
      rescue Errno::ENOENT
        raise ActiveStorage::FileNotFoundError
      end
    end
  end
end
