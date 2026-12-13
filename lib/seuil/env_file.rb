# frozen_string_literal: true

module Seuil
  # Fichier de configuration de l'installation par l'assistant (points 21-22, docs/installation-assistant.md) :
  # /config/seuil.env, une variable par ligne, `CLE='valeur'`. Ruby pur, sans Rails : lu par config/boot.rb (avant
  # Bundler), par l'assistant et par `bash` (`set -a; . /config/seuil.env`, conteneur MySQL). Les valeurs sont
  # toujours entre apostrophes, chaque apostrophe écrite `'\''` : le shell ne développe rien ($, `, \), donc un mot de
  # passe SMTP saisi ne peut rien exécuter. Fin de ligne et caractère nul refusés.
  module EnvFile
    class Invalid < StandardError; end

    KEY = /\A[A-Z][A-Z0-9_]*\z/
    LINE = /\A([A-Z][A-Z0-9_]*)='((?:[^']|'\\'')*)'\z/

    module_function

    def parse(text)
      text.each_line.with_object({}) do |raw, values|
        line = raw.chomp
        next if line.strip.empty? || line.lstrip.start_with?("#")

        match = LINE.match(line) or raise Invalid, "ligne illisible dans le fichier de configuration (#{line[/\A[A-Z0-9_]*/]})"
        values[match[1]] = match[2].gsub("'\\''", "'")
      end
    end

    def read(path) = parse(File.read(path, encoding: "UTF-8"))

    def dump(values)
      values.map do |key, value|
        key = key.to_s
        value = value.to_s
        raise Invalid, "nom de variable invalide : #{key}" unless key.match?(KEY)
        raise Invalid, "valeur sur plusieurs lignes refusée : #{key}" if value.match?(/[\r\n\0]/)

        "#{key}='#{value.gsub("'", "'\\\\''")}'\n"
      end.join
    end

    # Écriture atomique (fichier temporaire 0600 dans le même dossier, fsync, rename) : jamais un fichier à moitié écrit,
    # jamais lisible par un autre compte.
    def write(path, values, header: nil)
      tmp = "#{path}.tmp-#{Process.pid}-#{rand(1 << 32)}"
      File.open(tmp, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |f|
        f.write("# #{header}\n") if header
        f.write(dump(values))
        f.flush
        f.fsync
      end
      File.rename(tmp, path)
    ensure
      File.unlink(tmp) if tmp && File.exist?(tmp)
    end

    # config/boot.rb : variables du fichier ajoutées à ENV sans jamais écraser une variable déjà fixée (environnement
    # du conteneur, ligne de commande).
    def load_into(env, path, except: [])
      return false if path.to_s.empty? || !File.file?(path)

      read(path).each { |key, value| env[key] = value unless env.key?(key) || except.include?(key) }
      true
    end
  end
end
