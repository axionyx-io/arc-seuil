# frozen_string_literal: true

module Seuil
  module Adapters
    module Intranet
      # Contenu minimal (Q-L2-13) : titre, date, site, entreprise visiteuse, entité, public visé (VIS-12, équipes
      # concernées, transmis tel quel à l'intranet qui diffuse) ; les noms des visiteurs SEULEMENT si l'entité l'a activé
      # (Q-L3-7, liste vide sinon).
      Announcement = Data.define(:id, :title, :starts_at, :site, :company, :tenant, :audience, :visitors) do
        def initialize(audience: nil, visitors: [], **rest) = super

        def to_h = { id: id, title: title, starts_at: starts_at&.iso8601, site: site, company: company, tenant: tenant,
                     audience: audience, visitors: visitors }
      end
    end
  end
end
