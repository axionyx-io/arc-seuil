# frozen_string_literal: true

# Textes des messages Teams (NOT-06, NOT-04) : liste blanche fermée. Avis d'arrivée : le même contenu que l'e-mail à
# l'hôte (NOT-01), sans plus : nom et entreprise du visiteur, site, heure d'arrivée (fuseau du site), entrée (ADM-16),
# lieu d'attente.
# Jamais de photo, de règlement signé, de motif ni de téléphone.
module TeamsText
  TEMPLATES = %w[teams.visitor_arrived].freeze

  module_function

  def render(template, params, locale:)
    raise ArgumentError, "gabarit Teams inconnu" unless TEMPLATES.include?(template)

    I18n.with_locale(locale) do
      check_in = params.to_h.symbolize_keys.fetch(:check_in)
      site = check_in.site
      lines = [ I18n.t("teams.visitor_arrived.body", visitor: check_in.visitor.full_name, site: site.name,
                                                     time: check_in.arrived_at.in_time_zone(site.zone).strftime("%H:%M")) ]
      company = check_in.shown_company
      lines << I18n.t("teams.visitor_arrived.company", company: company) if company.present?
      # Comme l'e-mail (HostMailer, ADM-16) : l'entrée connue quand le site en a plusieurs, et son propre lieu d'attente.
      entrance = site.known_entrance_key(check_in.entrance_key)
      lines << I18n.t("teams.visitor_arrived.entrance", entrance: site.entrance_name(entrance)) if entrance && site.multiple_entrances?
      place = check_in.waiting_area
      lines << I18n.t("teams.visitor_arrived.waiting_area", place: place) if place.present?
      lines.join("\n")
    end
  end
end
