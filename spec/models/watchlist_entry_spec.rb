# frozen_string_literal: true

require "rails_helper"

RSpec.describe WatchlistEntry do
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "chiffre nom, entreprise et motif, et apparie en strict puis en approchant (SEC-01, SEC-02)" do
    entry = create(:watchlist_entry, first_name: "Jean-Luc", last_name: "Interdit", reason: "Incident 2025")
    raw = described_class.connection.select_one("SELECT first_name, last_name, reason FROM watchlist_entries WHERE id = #{entry.id}")
    expect(raw.values.join).not_to match(/Jean|Interdit|Incident/)

    expect(described_class.matches(first_name: "jean luc", last_name: "INTERDIT")).to eq([ entry ])
    expect(described_class.matches(first_name: "Jean-Luc", last_name: "Interdti")).to eq([ entry ]) # faute de frappe
    expect(described_class.matches(first_name: "Marie", last_name: "Autre")).to be_empty
  end
end
