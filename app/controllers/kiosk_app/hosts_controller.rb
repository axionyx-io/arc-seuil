# frozen_string_literal: true

module KioskApp
  # Recherche de l'hôte par le visiteur sans rendez-vous (KIO-04) : 3 lettres au moins, 10 résultats, hôtes de
  # l'entité choisie disponibles sur ce site (ADM-03) ; nom et service seulement, jamais d'e-mail ni de
  # téléphone (KIO-09). Limitée en débit par appareil (Rack::Attack) et journalisée sans le terme recherché.
  class HostsController < BaseController
    include TenantScoped

    allow_preview :index
    allow_remote :index # KIO-14
    before_action :refuse_unannounced_if_expected_only

    # Au téléphone du visiteur (KIO-14, décision d'Axionyx du 14/11 12h26, revue 8495119) : jamais une liste à parcourir,
    # recherche seule (3 lettres au moins), 5 résultats au plus, nom et entité seulement (jamais e-mail, service ni photo).
    REMOTE_LIMIT = 5

    def index
      query = params[:q].to_s.strip
      unless TenantDirectory.query_ok?(query)
        return render json: { error: "query_too_short", min: TenantDirectory::MIN_QUERY }, status: :unprocessable_content
      end

      remote = Current.kiosk_remote.present?
      hosts = TenantDirectory.new(chosen_tenant).search(query, limit: remote ? REMOTE_LIMIT : 10, site_settings: chosen_site_tenant.site_settings)
      Seuil::Audit.record("kiosk.search", subject: current_site, after: { "kind" => "hosts", "results" => hosts.size, "remote" => (true if remote) }.compact)
      render json: { hosts: hosts.map { |h| host_json(h, remote) } }
    rescue Seuil::Adapters::Directory::Base::Unavailable
      render json: { error: "directory_unavailable" }, status: :service_unavailable
    end

    private

    def host_json(host, remote)
      base = { id: TenantDirectory.host_token(host.login, chosen_tenant), name: host.name }
      remote ? base.merge(tenant: chosen_tenant.name) : base.merge(department: host.department)
    end
  end
end
