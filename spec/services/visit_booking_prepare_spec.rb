# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes (tableau de recette du lot 2) : INT-05.

# Titre d'annonce intranet (Q-L2-13, G5 PC2) : aucun nom de visiteur ni de l'hôte.
RSpec.describe VisitBooking, "#prepare!", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:host) { create(:user, name: "David Favre") }
  let(:type) { with_tenant(acme) { create(:visitor_type) } }

  def booking(title)
    with_tenant(acme) do
      described_class.new(actor: host, context: AuthContext.new(host, acme),
                          attributes: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 2.days.from_now.iso8601,
                                        announce: true, announcement_title: title },
                          visitors: [ { first_name: "Marie", last_name: "Curie", company: "Radium SA" } ], recurrence: nil).prepare!
    end
  end

  it "refuse un titre qui cite un visiteur ou l'hôte, accepte un titre sans nom" do
    [ "Visite de Mme Curie", "Accueil par David", "Délégation CURIÉ" ].each do |title|
      expect { booking(title) }.to raise_error(VisitBooking::Invalid) { |e| expect(e.errors).to have_key("announcement_title") }
    end
    expect(booking("Délégation de Radium SA").visit.announcement_title).to eq("Délégation de Radium SA")
  end
end
