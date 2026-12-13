# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-02 (purge de conservation), RGPD-04 (effacement et export d'une personne), NOT-07 (numéro
# de l'accord SMS donné par le lien, gardé sur la participation). Revue c120d86 (MEDIUM RGPD, Axionyx et
# Axionyx) : le numéro ne survit ni à la purge ni à l'effacement, même pour une visite SIGNÉE (participation
# gardée) ; il figure dans l'export.
# Numéro de l'accord SMS (visit_visitors.sms_phone) : export, purge et effacement.
RSpec.describe DataSubject, "#export", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  # Visite signée (passage avec signature : la participation est gardée par la purge), accord SMS par le lien.
  def signed_participation(at:)
    with_tenant(acme) do
      visitor = create(:visitor, last_name: "Curie", phone: nil)
      visit = create(:visit, site: site, scheduled_at: at)
      participation = create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true, sms_phone: "+41791234567")
      check_in = create(:check_in, visit: visit, site: site, visitor: visitor, arrived_at: at)
      create(:signature, visitor: visitor, check_in: check_in)
      participation
    end
  end

  it "vide le numéro à la purge de conservation d'une visite signée (participation gardée)" do
    participation = signed_participation(at: 3.years.ago)
    with_tenant(acme) { RetentionPurge.new.run! }
    with_tenant(acme) do
      expect(VisitVisitor.exists?(participation.id)).to be(true) # gardée : visite signée
      expect(participation.reload.sms_phone).to be_nil
    end
  end

  it "le montre dans l'export RGPD-04, puis le vide à l'effacement de la personne" do
    participation = signed_participation(at: 2.days.ago)
    visitor = with_tenant(acme) { participation.visitor }
    export = with_tenant(acme) { described_class.new(visitor).export }
    # m-a (contrôle du code du lot B) : l'accord Wi-Fi de la visite est exporté aussi.
    expect(export[:visits].map { |visit| visit[:sms] }).to eq([ { opted_in: true, wifi_consent: false, phone: "+41791234567" } ])
    with_tenant(acme) { described_class.new(visitor).erase! }
    with_tenant(acme) do
      expect(VisitVisitor.where(visitor_id: visitor.id).pluck(:sms_phone).compact).to be_empty
      raw = ActiveRecord::Base.connection.select_values("SELECT sms_phone FROM visit_visitors WHERE visitor_id = #{visitor.id}")
      expect(raw.compact).to be_empty
    end
  end
end
