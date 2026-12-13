# frozen_string_literal: true

# Serveur « neuf » pour les scripts de sauvegarde et de restauration (essai d'installation en conteneurs du 10/12) : un PATH qui reprend tous les
# exécutables du PATH courant SAUF les outils nommés et docker ; docker: :no_image pose un docker factice dont « image
# inspect » répond « absente » (code 1), docker: :absent n'en pose aucun. seuil_tool ne peut alors ni prendre l'outil de
# l'hôte ni l'image.
module BareServerPath
  def bare_server_path(dir, without: %w[age age-keygen ssh-keygen ruby], docker: :no_image)
    bin = Pathname(dir).join("bare-path")
    FileUtils.mkdir_p(bin)
    ENV.fetch("PATH").split(":").each do |folder|
      Dir.glob(File.join(folder, "*")).each do |tool|
        name = File.basename(tool)
        next if (without + [ "docker" ]).include?(name) || bin.join(name).exist? || !File.executable?(tool)

        File.symlink(tool, bin.join(name))
      end
    end
    if docker == :no_image
      File.write(bin.join("docker"), "#!/bin/sh\nexit 1\n")
      File.chmod(0o755, bin.join("docker"))
    end
    bin.to_s
  end
end

RSpec.configure { |config| config.include BareServerPath, type: :task }
