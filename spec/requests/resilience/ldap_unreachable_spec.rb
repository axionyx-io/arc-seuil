# frozen_string_literal: true

require "rails_helper"
require "socket"

# Exigences couvertes : KIO-04, SECU-03 (résilience : annuaire injoignable ou figé)
# Sans serveur LDAP : port fermé, puis serveur qui accepte la connexion et ne répond jamais (panne partielle, le cas
# le plus traître). Toute opération interactive lève Unavailable dans un délai borné, jamais une autre erreur.
RSpec.describe "Annuaire LDAP injoignable ou figé" do
  def adapter_on(port, timeout: 1)
    Seuil::Adapters::Directory::Ldap.new(config: { host: "127.0.0.1", port: port, base_dn: "dc=acme,dc=example", flavor: "openldap", timeout: timeout })
  end

  def closed_port
    server = TCPServer.new("127.0.0.1", 0)
    server.addr[1].tap { server.close }
  end

  it "port fermé : connexion, recherche d'hôte et fiche lèvent Unavailable" do
    adapter = adapter_on(closed_port)
    expect { adapter.authenticate("d.favre", "x") }.to raise_error(Seuil::Adapters::Directory::Base::Unavailable)
    expect { adapter.search_users("fav") }.to raise_error(Seuil::Adapters::Directory::Base::Unavailable)
    expect { adapter.find_user("d.favre") }.to raise_error(Seuil::Adapters::Directory::Base::Unavailable)
    expect(adapter.healthy?).to be(false)
  end

  it "serveur figé (accepte puis se tait) : Unavailable en moins de 2 × le délai, jamais une attente sans fin" do
    server = TCPServer.new("127.0.0.1", 0)
    sockets = []
    acceptor = Thread.new { loop { sockets << server.accept } }
    adapter = adapter_on(server.addr[1], timeout: 1)
    %i[search find].each do |operation|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      expect { operation == :search ? adapter.search_users("fav") : adapter.find_user("d.favre") }
        .to raise_error(Seuil::Adapters::Directory::Base::Unavailable)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 3
    end
  ensure
    acceptor&.kill
    sockets&.each(&:close)
    server&.close
  end
end
