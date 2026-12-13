# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : ADM-01, ADM-06, REC-08, VIS-01, URG-07 (décision d'Axionyx du 28/11 10h10, lot C). Le passage horaire
# `seuil:showcase` ne touche JAMAIS ce qu'un utilisateur a créé ou modifié : il crée seulement ce qui manque et fait avancer
# SES propres visites de démonstration (identifiant stable par créneau, jamais l'heure), si personne n'y a touché ; aucun
# réglage n'est reposé après le premier passage (installation).
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:demo) { Tenant.find_by!(slug: "demo") }
  let(:hq) { Site.find_by!(public_id: described_class.stable_site_id("hq")) }

  def pass! = expect { described_class.new.run }.to output(/Démo :/).to_stdout

  it "ne touche à rien de ce qu'un utilisateur a créé ou modifié, et fait toujours avancer ses propres visites" do # rubocop:disable RSpec/ExampleLength -- les 5 cas d'Axionyx dans un même passage
    travel_to(zone.local(2026, 11, 12, 7, 5)) { pass! } # installation (remise à neuf), avant le créneau de 09:00
    host = User.find_by!(login: "demo.hote")
    nine = zone.local(2026, 11, 12, 9, 0)
    mine = touched = untouched = nil
    with_tenant(demo) do
      # 1. Une visite créée par un utilisateur, pile à l'heure d'un créneau de démonstration (09:00).
      mine = Visit.create!(site: hq, host_user: host, created_by: host, visitor_type: VisitorType.find_by!(key: "visitor"),
                            scheduled_at: nine, duration_min: 60, purpose: "Visite d'Axionyx", status: "expected")
      VisitVisitor.create!(visit: mine, visitor: Visitor.create!(first_name: "Ann", last_name: "Exemple", email: "ann@exemple.example"))
      # 2. Une visite de démonstration modifiée par un utilisateur (journal « visit.updated »).
      touched = Visit.where(site: hq, status: "expected").where("scheduled_at > ?", nine).order(:scheduled_at).first
      touched.update!(purpose: "Motif changé à l'écran")
      Seuil::Audit.record("visit.updated", actor: host, subject: touched, after: { "fields" => [ "purpose" ] })
      untouched = Visit.where(site: hq, status: "expected").where.not(id: touched.id).where("scheduled_at > ?", nine).order(:scheduled_at).first
      # 4. Un type de visiteur modifié.
      VisitorType.find_by!(key: "delivery").update!(requires_approval: true)
      # 5. Un site modifié (textes de la borne).
      hq.site_tenant_for(demo).update_settings!(texts: { "welcome" => { "fr" => "Bienvenue chez Axionyx" } })
    end
    # 3. Un réglage vidé par un utilisateur.
    hq.update!(auto_checkout_at: nil)

    travel_to(zone.local(2026, 11, 12, 17, 5)) { pass! } # passage horaire, toute la journée écoulée

    with_tenant(demo) do
      expect(mine.reload.attributes.slice("status", "purpose")).to eq("status" => "expected", "purpose" => "Visite d'Axionyx")
      expect(mine.check_ins).to be_empty
      expect(touched.reload.status).to eq("expected") # jamais avancée : un utilisateur y a touché
      expect(touched.check_ins).to be_empty
      expect(untouched.reload.status).not_to eq("expected") # ses propres visites avancent toujours
      expect(VisitorType.find_by!(key: "delivery").requires_approval).to be(true)
      expect(hq.site_tenant_for(demo).reload.settings.dig("texts", "welcome", "fr")).to eq("Bienvenue chez Axionyx")
    end
    expect(hq.reload.auto_checkout_at).to be_nil
  end

  # Remise à neuf du soir (chaîne du soir, 28/11 21h02) : après le départ automatique de 19:00, l'arrivée posée à
  # « maintenant − 1 h » donnait une durée négative et seuil:showcase s'arrêtait (Visit invalide), la démo restant vide.
  [ [ 20, 5 ], [ 23, 30 ] ].each do |hour, minute|
    it "pose le jeu complet lors d'une remise à neuf à #{format('%02dh%02d', hour, minute)}, après le départ automatique" do
      at = zone.local(2026, 11, 12, hour, minute)
      travel_to(at) do
        pass!
        with_tenant(demo) do
          present = CheckIn.where(site: hq, left_at: nil, arrived_at: at.beginning_of_day..at).includes(:visit).to_a
          expect([ present.any?, present.map { |c| c.visit.duration_min }.min.positive? ]).to eq([ true, true ])
        end
      end
    end
  end

  it "le lendemain, crée les créneaux du jour sans dupliquer ceux de la veille" do
    travel_to(zone.local(2026, 11, 12, 7, 5)) { pass! }
    travel_to(zone.local(2026, 11, 13, 8, 5)) { pass! }
    travel_to(zone.local(2026, 11, 13, 9, 5)) { pass! }
    with_tenant(demo) do
      day = zone.local(2026, 11, 13).all_day
      seven = Visit.where(site: hq, scheduled_at: zone.local(2026, 11, 13, 7, 0))
      expect(seven.count).to eq(1) # un seul créneau de 07:00, jamais deux
      expect(Visit.where(site: hq, scheduled_at: day).count).to be >= described_class::TODAY.size
    end
  end
end
