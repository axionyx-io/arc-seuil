# frozen_string_literal: true

require "rails_helper"

# Phrase Wi-Fi du jour (Q2, G5 PC2 et contrôles) : générée par Seuil puis activée, ou saisie mais jamais devinable ni
# déjà utilisée parmi les dernières.
RSpec.describe SiteTenant, "#generate_wifi_passphrase!" do
  let(:acme) { create(:tenant, :acme) }
  let(:site_tenant) { create(:site, tenants: [ acme ]).site_tenant_for(acme) }

  def assign!(phrase)
    site_tenant.reload.assign_wifi_passphrase(phrase)
    site_tenant.save!
  end

  it "génère une phrase aléatoire en attente, active seulement à l'activation, différente à chaque fois" do
    assign!("Lundi-Ciel-2026")
    first = site_tenant.generate_wifi_passphrase!
    expect(first).to match(/\A[A-Za-z2-9]{4}(-[A-Za-z2-9]{4}){3}\z/)
    expect(site_tenant.reload.wifi_passphrase).to eq("Lundi-Ciel-2026") # pas encore active
    second = site_tenant.generate_wifi_passphrase!
    expect(second).not_to eq(first)
    site_tenant.activate_wifi_passphrase!
    expect(site_tenant.reload).to have_attributes(wifi_passphrase: second, wifi_passphrase_pending: nil)
    expect { site_tenant.activate_wifi_passphrase! }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it "refuse une phrase courte, triviale, devinable ou à motif courant" do
    %w[court aaaaaaaaaaaaaaaa password1234 azertyuiop12 123456789abc Bienvenue-2026 tout-en-minuscules].each do |phrase|
      expect { assign!(phrase) }.to raise_error(ActiveRecord::RecordInvalid), phrase
    end
    expect { assign!("une phrase assez longue pour passer") }.not_to raise_error # 20 caractères et plus
  end

  it "refuse la phrase active et toute phrase des 10 dernières (alternance A/B/A impossible)" do
    assign!("Lundi-Ciel-2026")
    assign!("Mardi-Pluie-2026")
    expect { assign!("Mardi-Pluie-2026") }.to raise_error(ActiveRecord::RecordInvalid, /identique/)
    expect { assign!("Lundi-Ciel-2026") }.to raise_error(ActiveRecord::RecordInvalid, /identique/)
    expect(site_tenant.reload.wifi_passphrase_digests.size).to eq(2)
    expect(site_tenant.wifi_passphrase_digests.join).not_to include("Lundi") # empreintes, jamais les phrases
    expect(site_tenant.update(wifi_passphrase_updated_at: Time.current + 1.day)).to be(false) # date sans phrase
  end

  # Instabilité de la CI (02/12, showcase_hourly_spec « Phrase Wi-Fi du jour trop simple ») : le tirage aléatoire pouvait
  # donner une phrase que la règle de solidité refuse ensuite à l'activation (motif courant formé à cheval sur deux groupes,
  # « gast », « wifi »…). Une phrase générée est TOUJOURS acceptée par la règle : un tirage refusé est retiré.
  it "ne génère jamais une phrase que la règle de solidité refuse à l'activation" do
    alphabet = SiteTenant::WIFI_PASSPHRASE_ALPHABET
    weak = "gastQwRt-Xy7z-Mn8p".delete("-").chars # « gast » : motif courant
    strong = "Hb3kTr9vPx4wZc6m".chars
    draws = (weak + strong).map { |char| alphabet.index(char) }
    allow(SecureRandom).to receive(:random_number).with(alphabet.size) { draws.shift }
    phrase = site_tenant.generate_wifi_passphrase!
    expect(phrase).to eq("Hb3k-Tr9v-Px4w-Zc6m")
    expect { site_tenant.activate_wifi_passphrase! }.not_to raise_error
  end
end
