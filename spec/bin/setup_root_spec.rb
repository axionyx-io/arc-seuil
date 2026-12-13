# frozen_string_literal: true

require "rails_helper"
require "open3"
require "tmpdir"
require "yaml"

# Exigences couvertes : V2-21 (installation à blanc, Axionyx 10/12 00:07Z). bin/setup lancé en root exportait UID=0 :
# le Dockerfile échouait sur « useradd -u 0 » (exit 4). Il refuse désormais clairement, avant tout appel à Docker.
# L'installation exploitant (compose.community.yaml), elle, se lance en root : aucun UID/GID ne lui est transmis, l'image
# garde l'utilisateur app des valeurs par défaut du Dockerfile, jamais root.
RSpec.describe "Lancement en root : bin/setup refusé, installation exploitant sans UID transmis", type: :task do
  # Faux « id » (root) et faux « docker » qui laisse une trace s'il est appelé.
  def run_setup_as(uid)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "id"), "#!/bin/sh\necho #{uid}\n")
      File.write(File.join(dir, "docker"), "#!/bin/sh\ntouch #{dir}/docker-called\nexit 1\n")
      File.chmod(0o755, File.join(dir, "id"), File.join(dir, "docker"))
      out, err, status = Open3.capture3({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "SEUIL_IN_CONTAINER" => "0" },
                                        Rails.root.join("bin/setup").to_s)
      [ status.exitstatus, out + err, File.exist?(File.join(dir, "docker-called")) ]
    end
  end

  it "bin/setup en root : refus clair, sans jamais appeler Docker" do
    expect(run_setup_as(0)).to match([ 1, /lancez bin\/setup avec un utilisateur non root : l'application ne tourne pas en root/, false ])
  end

  it "bin/setup hors root : la garde laisse passer (Docker est appelé ensuite)" do
    code, out, docker_called = run_setup_as(1001)
    expect([ code, out.include?("non root"), docker_called ]).to eq([ 1, false, true ])
  end

  it "compose.community.yaml ne transmet aucun UID ni GID, et l'image garde un utilisateur app non root" do
    text = Rails.root.join("compose.community.yaml").read
    expect(text).not_to match(/\bUID\b|\bGID\b/)
    services = YAML.safe_load(text, aliases: true).fetch("services")
    expect(services.values.filter_map { |service| service["user"] }).to eq([])
    dockerfile = Rails.root.join("Dockerfile").read
    expect(dockerfile.scan(/^ARG (UID|GID)=(\d+)$/).map { |_, value| value.to_i }).to all(be_positive)
    production = dockerfile[/^FROM \S+ AS production$.*/m]
    expect(production.scan(/^USER (\S+)$/).flatten).to eq([ "app" ])
  end
end
