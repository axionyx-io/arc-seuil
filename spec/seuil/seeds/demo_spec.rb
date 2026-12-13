# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo").to_s

# Jeu de démonstration de la recette du lot 1 : idempotent, des visiteurs attendus aujourd'hui sur chaque siège,
# un règlement de sécurité par entité, aucun e-mail ni job mis en file. V2-2 : un visiteur déjà venu (Jean Specimen, passage
# clos il y a 3 jours, sans rendez-vous du jour) pour « Je suis déjà venu·e » ; V2-1 : trois employés déclarés par siège.
RSpec.describe Seuil::Seeds::Demo do
  def seed! = expect { described_class.new.run }.to output(/Seeds : 2 entités/).to_stdout

  it "prépare deux entités prêtes pour une démonstration, sans doublon au second passage" do
    seed!
    seed!
    acme = Tenant.find_by!(slug: "acme")
    counts = with_tenant(acme) do
      [ Visit.where(status: "expected").count, Visitor.shared.count, Visitor.where.not(owner_user_id: nil).count,
        Policy.where(kind: "safety", active: true).count, VisitorType.count,
        Visit.where(status: "expected").pluck(:scheduled_at).map { |t| t.in_time_zone("Europe/Zurich").to_date }.uniq,
        Visit.where(status: "left").count, SiteStaff.count ]
    end
    expect(counts).to eq([ 3, 3, 1, 1, 5, [ Time.current.in_time_zone("Europe/Zurich").to_date ], 1, 3 ])
    expect(with_tenant(Tenant.find_by!(slug: "globex")) { Visit.count }).to eq(1)
    expect([ *Tenant.all.map { |t| with_tenant(t) { Notification.count } }, SolidQueue::Job.count ]).to eq([ 0, 0, 0 ])
    hall = Site.find_by!(name: "Hall commun")
    expect(hall.site_tenant_for(acme).site_settings.text("waiting_area", "de")).to eq("Empfangslounge, Erdgeschoss")
  end

  it "remet les visites du jour un autre jour" do
    seed!
    travel_to(2.days.from_now) do
      seed!
      expect(with_tenant(Tenant.find_by!(slug: "acme")) { Visit.count }).to eq(7) # 3 + 3 du jour, + la venue passée (V2-2)
    end
  end
end
