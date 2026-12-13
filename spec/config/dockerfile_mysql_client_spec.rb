# frozen_string_literal: true

require "spec_helper"

# Exigences couvertes : V2-21, SECU-05. Essai d'installation en conteneurs du 10/12 (Axionyx 13h07-13h12, revue de code 12h07-12h09) : le client MySQL
# des images est celui d'Oracle, copié de l'image officielle figée par l'empreinte de son index. La version est celle
# du serveur fourni (compose), jamais le client MariaDB de Debian, qui ignore --ssl-mode et retombe en clair avec --ssl.
RSpec.describe "Dockerfile : client MySQL Oracle" do
  let(:root) { File.expand_path("../..", __dir__) }
  let(:dockerfile) { File.read(File.join(root, "Dockerfile")) }
  let(:image) { dockerfile[/^ARG MYSQL_CLIENT_IMAGE=(\S+)$/, 1].to_s }
  let(:server_tags) do
    %w[compose.yaml compose.community.yaml].map { |file| File.read(File.join(root, file))[/^\s+image: (mysql:\S+)/, 1] }
  end

  it "une seule source, figée par l'empreinte d'index, même version que le serveur MySQL des deux compose" do
    expect(dockerfile.scan(/^ARG MYSQL_CLIENT_IMAGE=/).size).to eq(1)
    expect(image).to match(/\Amysql:\d+\.\d+\.\d+@sha256:\h{64}\z/)
    expect(server_tags).to eq([ image.split("@").first ] * 2)
  end

  it "aucun étage n'installe le client MariaDB ; chaque étage qui le copie contrôle bibliothèques et version au build" do
    instructions = dockerfile.lines.reject { |line| line.lstrip.start_with?("#") }.join # le commentaire cite l'ancien client
    expect(instructions).not_to match(/default-mysql-client|mariadb-client/)
    copies = dockerfile.scan(%r{^COPY --from=mysql-client /usr/bin/mysql /usr/bin/mysqldump /usr/bin/mysqladmin /opt/mysql-client/bin/$})
    checks = dockerfile.scan(/grep "not found"/)
    expect([ copies.size, checks.size, dockerfile.scan(/client MariaDB encore présent/).size ]).to eq([ 2, 2, 2 ])
    # base (dev, test, CI, production-build) et production : les deux étages qui partent de RUBY_IMAGE.
    expect(dockerfile.scan(/^FROM \$\{RUBY_IMAGE\} AS (\w+)/).flatten).to eq(%w[base production])
    expect(dockerfile).to include("libmariadb3 libncurses6", "default-libmysqlclient-dev libncurses6")
  end

  # revue de code 13h47 : /etc/mysql (mariadb-common) reste lu par le client Oracle ; une option TLS héritée d'un fichier fait
  # échouer le build. Contre-épreuve au build réel : essai d'installation en conteneurs (conf.d « ssl-mode=DISABLED » déposé → échec).
  it "chaque étage qui copie le client refuse au build une option TLS héritée (mysql et mysqldump --print-defaults)" do
    expect(dockerfile.scan(/for b in mysql mysqldump; do defaults=\$\("\$b" --print-defaults\)/).size).to eq(2)
    expect(dockerfile.scan(/\*\[Ss\]\[Ss\]\[Ll\]\*\) echo "client MySQL : option TLS héritée/).size).to eq(2)
  end

  # Axionyx 15h03 : la licence d'Oracle accompagne le binaire distribué ; présence et version contrôlées au build.
  # Lecture dans l'image réelle (ls, sha256) : essai d'installation en conteneurs.
  it "chaque étage qui copie le client copie aussi LICENSE et README d'Oracle et contrôle la version de la licence" do
    license = %r{^COPY --from=mysql-client /usr/share/doc/mysql-community-server-minimal/LICENSE /usr/share/doc/mysql-community-server-minimal/README /opt/mysql-client/$}
    expect(dockerfile.scan(license).size).to eq(2)
    expect(dockerfile.scan(%r{grep -q "\^MySQL \$\{version\} Community\\\$" /opt/mysql-client/LICENSE \|\| \{ echo "client MySQL : licence d'Oracle absente}).size).to eq(2)
  end
end
