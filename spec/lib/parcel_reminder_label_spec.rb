# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-01 (audit neutre du 26/11 : relance des colis réglée à 1 heure, 3 rappels puis plus rien ;
# le libellé du réglage ne disait pas ce plafond). Le libellé, dans chaque langue, cite le plafond du code.
RSpec.describe Parcel do
  it "annonce le plafond des relances (Parcel::MAX_REMINDERS) dans le libellé du réglage, FR/DE/EN" do
    %w[fr de en].each do |locale|
      label = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "admin", "parcel_reminder_hours")
      expect(label).to include(described_class::MAX_REMINDERS.to_s), locale
    end
  end
end
