# frozen_string_literal: true

require "rails_helper"

RSpec.describe WifiCredential do
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "produit un QR Wi-Fi au format WIFI: et chiffre le mot de passe (NOT-03, INT-04)" do
    cred = create(:wifi_credential, ssid: "Acme;Guest", password: "p:ss,word")
    expect(cred.qr_payload).to eq('WIFI:T:WPA;S:Acme\;Guest;P:p\:ss\,word;;')
    raw = described_class.connection.select_value("SELECT password FROM wifi_credentials WHERE id = #{cred.id}")
    expect(raw).not_to include("word")
    expect(build(:wifi_credential, valid_until: 1.hour.ago)).not_to be_valid
    tricky = build(:wifi_credential, ssid: 'A"cme', password: 'p\\w;d')
    expect(tricky.qr_payload).to eq('WIFI:T:WPA;S:A\"cme;P:p\\\\w\;d;;') # \ ; , : " échappés (plan §4.5)
  end
end
