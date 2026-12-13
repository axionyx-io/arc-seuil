# frozen_string_literal: true

require "rails_helper"

RSpec.describe User do
  it "chiffre le téléphone et les secrets TOTP en base (SECU-01)" do
    user = create(:user, phone: "+41 21 000 00 00", otp_secret: "BASE32SECRET")
    raw = described_class.connection.select_one("SELECT phone, otp_secret FROM users WHERE id = #{user.id}")
    expect(raw["phone"]).not_to include("21 000")
    expect(raw["otp_secret"]).not_to include("BASE32SECRET")
    expect(user.reload.phone).to eq("+41 21 000 00 00")
  end

  it "normalise le login et l'e-mail" do
    user = create(:user, login: "  A.Martin ", email: " A.Martin@Acme.example ")
    expect(user.login).to eq("a.martin")
    expect(user.email).to eq("a.martin@acme.example")
  end

  it "exige un mot de passe long pour un compte local et interdit un ad_guid" do
    expect(build(:user, :local, password: "court")).not_to be_valid
    expect(build(:user, :local, password: nil)).not_to be_valid
    expect(build(:user, :local, ad_guid: "x")).not_to be_valid
    expect(build(:user, :local)).to be_valid
  end

  it "refuse un login ou un ad_guid en double" do
    create(:user, login: "a.martin", ad_guid: "guid-1")
    expect(build(:user, login: "A.MARTIN")).not_to be_valid
    expect(build(:user, ad_guid: "guid-1")).not_to be_valid
  end
end
