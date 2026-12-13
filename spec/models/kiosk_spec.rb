# frozen_string_literal: true

require "rails_helper"

RSpec.describe Kiosk do
  let(:kiosk) { create(:kiosk) }

  it "s'active par un code à usage unique puis s'authentifie par son jeton d'appareil (ADM-11, SECU-05)" do
    code = kiosk.issue_activation_code!
    expect(code).to match(/\A[A-Z2-9]{8}\z/)
    expect(kiosk.activation_code_digest).not_to eq(code)

    activated, token = described_class.activate!(code.downcase, user_agent: "iPad")
    expect(activated).to eq(kiosk)
    expect(token).to be_present
    expect(kiosk.reload.device_token_digest).to eq(described_class.digest_token(token))
    expect(kiosk.activation_code_digest).to be_nil
  end

  it "n'accepte un code qu'une fois et n'authentifie que le bon jeton" do
    code = kiosk.issue_activation_code!
    _, token = described_class.activate!(code)
    expect(described_class.activate!(code)).to be_nil
    expect(described_class.authenticate(token)).to eq(kiosk)
    expect(described_class.authenticate("faux")).to be_nil
  end

  it "refuse un code expiré" do
    code = kiosk.issue_activation_code!
    travel_to(Kiosk::ACTIVATION_CODE_TTL.from_now + 1.second) do
      expect(described_class.activate!(code)).to be_nil
    end
  end

  it "ne s'authentifie plus après révocation et redevient hors ligne" do
    code = kiosk.issue_activation_code!
    _, token = described_class.activate!(code)
    expect(kiosk.reload).to be_online
    kiosk.revoke!
    expect(described_class.authenticate(token)).to be_nil
    expect(kiosk).not_to be_active
    travel_to(10.minutes.from_now) { expect(kiosk).not_to be_online }
  end
end
