# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, PERF-01, PERF-04 (fusion du lot C, CI e9572e82 : deadlocks sous charge à /kiosk/check_ins).
# La reconstruction des jetons de recherche d'une NOUVELLE fiche n'émet aucun DELETE (pas de verrou d'écart sur une plage
# vide) ; celle d'une fiche renommée efface ses anciens jetons par leur clé primaire.
RSpec.describe VisitorSearchToken do
  let(:tenant) { create(:tenant, :acme) }

  def deletes_during
    sql = []
    callback = ->(*, payload) { sql << payload[:sql] if payload[:sql].match?(/\ADELETE/i) }
    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }
    sql
  end

  it "ne lance aucun DELETE pour une nouvelle fiche, et lui crée ses jetons" do
    with_tenant(tenant) do
      visitor = nil
      expect(deletes_during { visitor = Visitor.create!(first_name: "Claire", last_name: "Fontaine", email: "claire@exemple.example") }).to eq([])
      expect(described_class.where(visitor_id: visitor.id).count).to be_positive
    end
  end

  it "efface les jetons d'une fiche renommée par leur clé primaire, jamais par visitor_id" do
    with_tenant(tenant) do
      visitor = Visitor.create!(first_name: "Claire", last_name: "Fontaine", email: "claire@exemple.example")
      old_ids = described_class.where(visitor_id: visitor.id).pluck(:id)
      deletes = deletes_during { visitor.update!(last_name: "Martin") }
      expect(deletes).not_to be_empty
      expect(deletes).to all(match(/`visitor_search_tokens`\.`id` IN/))
      expect(described_class.where(id: old_ids)).to be_empty
      expect(described_class.where(visitor_id: visitor.id).count).to be_positive
    end
  end
end
