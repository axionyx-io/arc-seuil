# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-01, INT-08 (audit neutre du 26/11, libellés) : l'objet de l'avis d'arrivée portait « (—) »
# quand le visiteur n'a pas d'entreprise ; un webhook refusé disait « Url n'est pas valide » (nom technique du champ).
RSpec.describe HostMailer do # libellés de l'objet et du champ d'un webhook (audit neutre du 26/11)
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  def subject_for(company)
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: company)
      check_in = create(:check_in, visit: create(:visit, site: site), site: site, visitor: visitor)
      HostMailer.with(check_in: check_in).visitor_arrived.message.subject
    end
  end

  it "n'écrit l'entreprise entre parenthèses que si elle existe, dans chaque langue" do
    %w[fr de en].each do |locale|
      I18n.with_locale(locale) do
        expect(subject_for(nil)).not_to include("(", "—")
        expect(subject_for("Radium SA")).to include("(Radium SA)")
      end
    end
  end

  it "nomme le champ d'un webhook « Adresse (URL) », pas « Url »" do
    with_tenant(acme) do
      endpoint = WebhookEndpoint.new(url: "ftp://exemple", events: [ "visit.created" ], secret: "x" * 64)
      endpoint.validate
      expect(endpoint.errors.full_messages.join).to include("Adresse (URL)")
      expect(endpoint.errors.full_messages.join).not_to match(/\AUrl /)
    end
  end
end
