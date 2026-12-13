# frozen_string_literal: true

require "spec_helper"
require "open3"

# Exigences couvertes : V2-21. G5 FINAL M2 (revue de code 10h43 (e), Axionyx 11h43) : database_check.rb puis forms.rb utilisaient
# une constante d'un autre fichier sans le charger ; masqué tant que tout passait par app.rb (NameError avalé en
# « injoignable » dans un rescue large). Garde : CHAQUE fichier du dossier, chargé SEUL dans un processus neuf, résout
# toutes les constantes de l'assistant qu'il nomme (corps de méthode compris : la résolution ne dépend pas d'un appel).
# server.rb est un script (il démarre l'assistant) : on charge ses seuls require_relative, puis on résout ses constantes.
RSpec.describe "lib/seuil/installer : chaque fichier se charge seul" do # rubocop:disable RSpec/DescribeClass
  dir = File.expand_path("../../../../lib/seuil/installer", __dir__)
  files = Dir[File.join(dir, "*.rb")].sort
  # Constantes de 1er niveau de Seuil::Installer (indentation de 4) ; les classes imbriquées (Runner::Failed) se nomment
  # depuis leur classe.
  installer_names = files.flat_map { |file| File.read(file).scan(/^    (?:class|module) ([A-Z]\w*)/).flatten }
  # Code seul : lignes de commentaire et commentaires de fin de ligne retirés (un nom cité en commentaire ne charge rien).
  code_of = ->(file) { File.read(file).lines.reject { |line| line.lstrip.start_with?("#") }.map { |line| line.sub(/\s#\s.*$/, "") }.join }

  it "le dossier compte ses 9 fichiers (un fichier ajouté entre dans la garde)" do
    expect(files.map { |file| File.basename(file) }).to eq(%w[app.rb config_keys.rb config_store.rb database_check.rb forms.rb gate.rb headers.rb runner.rb server.rb])
  end

  files.each do |file|
    it "#{File.basename(file)} : chargé seul, chaque constante nommée se résout" do
      source = code_of.call(file)
      bare = source.scan(/(?<![:\w])(#{installer_names.join('|')})(?:::(\w+))?\b/).map { |name, inner| [ "Seuil::Installer::#{name}", inner ].compact.join("::") }
      qualified = source.scan(/\b(Seuil(?:::[A-Z]\w*)+)/).flatten
      names = (bare + qualified).uniq.reject { |name| name.end_with?("::Installer") }
      loader = if File.basename(file) == "server.rb"
                 File.read(file).scan(/^require_relative "([^"]+)"/).flatten.map { |rel| "require #{File.join(dir, rel).inspect}" }.join(";")
      else
                 "require #{file.inspect}"
      end
      script = "#{loader}; missing = #{names.inspect}.reject { |n| Object.const_get(n) rescue nil }; puts missing.join(',')"
      out, err, status = Open3.capture3("ruby", "-e", script)
      expect([ status.success?, out.strip, err[/\w+Error[^\n]*/] ]).to eq([ true, "", nil ])
    end
  end
end
