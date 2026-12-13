# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-01, KIO-10, VIS-07
# Audit neutre du 26/11 : « Groupe de 3 personnes (responsable : la personne ci-dessus) » répété dans l'avis d'arrivée de
# CHAQUE membre d'un groupe importé. La mention du groupe ne vaut que pour la personne qui le représente seule (borne :
# responsable et nombre de participants) ; pour une visite de plusieurs visiteurs nommés, l'avis dit « Visite de N visiteurs ».
RSpec.describe HostMailer do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:group) { with_tenant(acme) { VisitorType.install_defaults!.find(&:group_visit) } }

  def mail_for(check_in) = with_tenant(acme) { I18n.with_locale(:fr) { described_class.with(check_in: check_in).visitor_arrived.message.text_part.decoded } }

  def arrivals(participants, names)
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: group, participants_count: participants)
      names.map do |name|
        visitor = create(:visitor, last_name: name)
        create(:visit_visitor, visit: visit, visitor: visitor)
        create(:check_in, visit: visit, site: site, visitor: visitor)
      end
    end
  end

  it "dit « Groupe de 6 » pour le responsable seul, « Visite de 3 personnes » (forme neutre) pour chaque membre d'un groupe nommé" do
    expect(mail_for(arrivals(6, %w[Responsable]).first)).to include("Groupe de 6 personnes")
    texts = arrivals(3, %w[Un Deux Trois]).map { |check_in| mail_for(check_in) }
    expect(texts).to all(include("Visite de 3 personnes"))
    expect(texts.join).not_to include("Groupe de 3 personnes")
  end
end
