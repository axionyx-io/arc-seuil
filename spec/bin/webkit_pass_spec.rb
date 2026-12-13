# frozen_string_literal: true

require "rails_helper"
require "open3"

# Exigences couvertes : CDC §7.5 (passe Safari de la borne ; précision d'Axionyx du 28/11 12h56). Sans WebKit (image de
# test normale, bin/ci), les exemples `:webkit` sont sautés BRUYAMMENT : la sortie de RSpec dit « WebKit absent : passe
# Safari NON exécutée » avec le nombre d'exemples sautés ; demandée explicitement (SEUIL_WEBKIT=1, bin/webkit-pass) sans
# WebKit, la suite échoue. Prouvé dans un RSpec séparé qui ne charge que spec/support/webkit_pass.rb (ni Rails ni base).
RSpec.describe "Passe Safari : WebKit absent, jamais en silence", type: :task do
  let(:dir) { Pathname.new(Dir.mktmpdir("webkit-pass", Rails.root.join("tmp"))) }
  let(:spec_file) do
    dir.join("probe_spec.rb").tap do |file|
      file.write(<<~RUBY)
        require #{Rails.root.join('spec/support/webkit_pass').to_s.inspect}
        RSpec.describe("borne en Safari", :webkit) { it("parcours") {}; it("signature") {} }
        RSpec.describe("modèle") { it("valide") {} }
      RUBY
    end
  end

  after { FileUtils.rm_rf(dir) }

  def run_probe(browsers:, requested: false)
    env = { "PLAYWRIGHT_BROWSERS_PATH" => browsers.to_s, "SEUIL_WEBKIT" => requested ? "1" : nil, "SPEC_OPTS" => nil }
    Open3.capture2e(env, RbConfig.ruby, "-S", "rspec", "--options", File::NULL, spec_file.to_s, chdir: Rails.root.to_s)
  end

  it "saute les exemples :webkit en le disant, avec leur nombre, et la suite reste verte" do
    FileUtils.mkdir_p(dir.join("browsers/chromium-1"))
    output, status = run_probe(browsers: dir.join("browsers"))
    expect(output).to include("*** WebKit absent : passe Safari NON exécutée (2 exemples :webkit sautés ;")
    expect(output).to include("1 example, 0 failures")
    expect(status.exitstatus).to eq(0)
  end

  it "échoue quand la passe est demandée (SEUIL_WEBKIT=1) et que WebKit manque" do
    output, status = run_probe(browsers: "", requested: true)
    expect(output).to include("WebKit absent : passe Safari NON exécutée : SEUIL_WEBKIT=1 demandé")
    expect(status.exitstatus).not_to eq(0)
  end

  it "lance les exemples :webkit, sans bannière, quand WebKit est installé" do
    FileUtils.mkdir_p(dir.join("browsers/webkit-2370"))
    FileUtils.touch(dir.join("browsers/webkit-2370/INSTALLATION_COMPLETE"))
    output, status = run_probe(browsers: dir.join("browsers"))
    expect(output).not_to include("WebKit absent")
    expect(output).to include("3 examples, 0 failures")
    expect(status.exitstatus).to eq(0)
  end
end
