# frozen_string_literal: true

# Envoi d'un fichier du thème (logo, fond) : déchiffré à la volée, jamais interprété par le navigateur comme
# un document actif. Un SVG reçoit une CSP « sandbox » sans script ; tous portent nosniff (plan §4.5).
module ThemeAssetSending
  extend ActiveSupport::Concern

  private

  # version : celle de l'URL servie à la tablette. Un fichier qu'une version publiée garde est
  # servi même si la fiche a changé de logo depuis ; sinon (ou sans version) le fichier de la fiche, comme avant.
  def send_theme_asset(site_tenant, kind, version: nil)
    raise ActiveRecord::RecordNotFound unless SiteTenant::THEME_ASSETS.key?(kind.to_s)

    current = site_tenant.public_send(kind.to_s)
    kept = kept_theme_asset(site_tenant, version) if version.present? && site_tenant.asset_version(kind.to_s) != version
    attachment = kept || (current.attached? ? current : nil)
    raise ActiveRecord::RecordNotFound unless attachment

    response.headers["Content-Security-Policy"] = "default-src 'none'; style-src 'unsafe-inline'; sandbox"
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Cache-Control"] = "private, max-age=86400"
    send_data attachment.download, type: attachment.content_type, disposition: "inline",
                                   filename: "#{kind}#{File.extname(attachment.filename.to_s)}"
  end

  # Blob gardé par une version de CETTE entité sur CE site (jamais d'une autre entité : portée et site_id).
  def kept_theme_asset(site_tenant, version)
    ActsAsTenant.with_tenant(site_tenant.tenant) do
      KioskRelease.live.for_site(site_tenant.site).newest_first.limit(20).each do |release|
        blob = release.theme_asset_blob(version.to_s)
        return blob if blob
      end
    end
    nil
  end

  # Vérifie et enregistre les fichiers du thème transmis (logo, logo SVG assaini, fond) ou leur retrait.
  def attach_theme_assets!(site_tenant)
    # DECISIONS Axionyx 03h52 : logo et fond attendent « Publier ». Une entité encore sans version garde d'abord ce que
    # la tablette sert (version n°1 figée, comme pour la couleur : SiteTenant#update_settings!), puis le fichier change
    # sur la fiche seulement.
    touched = SiteTenant::THEME_ASSETS.keys.any? { |kind| params["remove_#{kind}"].present? || params[kind].present? }
    KioskPublication.publish_initial!(site_tenant, strict: false) if touched
    changed = SiteTenant::THEME_ASSETS.filter_map do |kind, rule|
      site_tenant.public_send(kind).purge_later if params["remove_#{kind}"].present?
      next kind if params["remove_#{kind}"].present? && params[kind].blank?
      next if (file = params[kind]).blank?

      check = UploadCheck.call(file, allowed: rule[:types], max_bytes: rule[:max_bytes])
      body = file.read if check.ok?
      body = SvgSanitizer.call(body) if check.content_type == "image/svg+xml"
      if !check.ok? || body.blank?
        site_tenant.errors.add(:base, "#{SiteTenant.human_attribute_name(kind)} : " +
                                      t("app.admin.uploads.#{check.error || :type}", max: rule[:max_bytes] / 1.megabyte))
        raise ActiveRecord::RecordInvalid, site_tenant
      end
      site_tenant.public_send(kind).attach(io: StringIO.new(body), filename: "#{kind}#{File.extname(file.original_filename.to_s).first(5)}",
                                           content_type: check.content_type)
      kind
    end
    Seuil::Audit.record("site_tenant.updated", subject: site_tenant.site, after: { "fields" => changed }) if changed.any?
  end
end
