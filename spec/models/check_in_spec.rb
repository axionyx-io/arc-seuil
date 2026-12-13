# frozen_string_literal: true

require "rails_helper"

RSpec.describe CheckIn do
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "valide les cohérences temporelles et les énumérations" do
    expect(build(:check_in, left_at: 1.hour.ago, arrived_at: Time.current)).not_to be_valid
    expect(build(:check_in, origin: "teleport")).not_to be_valid
    expect(build(:badge, sync_state: "lost")).not_to be_valid
    expect(build(:notification, channel: "pigeon")).not_to be_valid
    expect(build(:evacuation, ended_at: 1.hour.ago, started_at: Time.current)).not_to be_valid
    expect(build(:task, confirmed_via: "mail")).not_to be_valid
  end

  it "attache une photo chiffrée sur le disque (SECU-01)" do
    check_in = create(:check_in)
    check_in.photo.attach(io: StringIO.new("PNGDATA-#{'x' * 100}"), filename: "photo.png", content_type: "image/png")
    stored = Dir.glob(Rails.root.join("tmp/storage/**/*")).select { |f| File.file?(f) }.max_by { |f| File.mtime(f) }
    expect(File.binread(stored)).not_to include("PNGDATA")
    expect(check_in.photo.download).to start_with("PNGDATA")
  end
end
