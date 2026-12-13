# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-09 (« heure prévue » : seule une visite pré-annoncée en a une ; Visit#announced? = créateur
# présent), STA-01 (arrivées « annoncées » des statistiques, même règle). Garde (revues cdc_apres_correctifs_vague2 et
# review_4be2e78 du 13/11, LOW) : tout chemin qui crée une visite est nommé ici ; un nouveau chemin (import, API en
# écriture, agenda) échoue tant qu'on n'a pas décidé s'il pose le créateur (pré-annonce) ou non (sans rendez-vous).
RSpec.describe Visit, "#announced?", :roles do
  # Fichier → rôle du chemin. « announced » : la création pose created_by ; « walk_in » : jamais (pas d'heure prévue).
  let(:paths) do
    {
      "app/services/visit_booking.rb" => :announced, # pré-annonce (écran, assistant), created_by: @actor
      "app/services/visit_recurrence.rb" => :announced, # occurrences : parent.dup, created_by hérité
      "app/services/arrival_recorder.rb" => :walk_in, # sans rendez-vous (kiosque et accueil)
      # Aperçu des e-mails (V2 point 15, G10) : visite d'exemple dans une transaction ANNULÉE, jamais enregistrée.
      "app/services/email_sample.rb" => :preview,
      # Hors produit (revue 51c8165, LOW) : jeux de démonstration et de test d'intrusion, jamais servis aux clients.
      "db/seeds/demo.rb" => :demo, "db/seeds/showcase.rb" => :demo, "lib/tasks/seuil_pentest.rake" => :demo
    }
  end
  let(:creation) { /\bVisit\.(?:new|create!?|insert_all!?|upsert_all!?|find_or_create_by!?)\b|\bvisits\.(?:new|build|create!?)\b|\b(?:parent|visit|root)\.dup\b/ }

  it "ne connaît aucun autre chemin de création que ceux nommés" do
    found = Dir[Rails.root.join("app/**/*.rb"), Rails.root.join("lib/**/*.rb"), Rails.root.join("lib/tasks/**/*.rake"),
                 Rails.root.join("db/seeds.rb"), Rails.root.join("db/seeds/**/*.rb")].select { |path| File.read(path).match?(creation) }
    expect(found.map { |path| Pathname(path).relative_path_from(Rails.root).to_s }).to match_array(paths.keys)
  end

  it "pose le créateur sur la pré-annonce, le fait hériter aux occurrences, et jamais sur un sans-rendez-vous" do
    expect(File.read(Rails.root.join("app/services/visit_booking.rb"))).to match(/Visit\.new\(.*created_by: @actor/)
    acme = create(:tenant, :acme)
    with_tenant(acme) do
      site = create(:site, tenants: [ acme ])
      host = create(:user)
      parent = create(:visit, site: site, host_user: host, created_by: host, scheduled_at: 1.day.from_now,
                              recurrence: { "freq" => "weekly", "interval" => 1, "until" => 3.weeks.from_now.to_date.iso8601 })
      VisitRecurrence.extend!(parent)
      expect(VisitRecurrence.series(parent).map(&:announced?)).to all(be(true))
      walk_in = ArrivalRecorder.walk_in!(site: site, visitor: Visitor.new(first_name: "Lise", last_name: "Meitner"), host_user: host,
                                         visitor_type: create(:visitor_type), origin: "kiosk")
      expect(walk_in.visit.announced?).to be(false)
    end
  end
end
