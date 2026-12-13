# frozen_string_literal: true

require "rails_helper"

# KIO-05, relecture b09 : une signature est une preuve intangible.
RSpec.describe Signature do
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "est en lecture seule une fois enregistrée, y compris en base (trigger)" do
    signature = create(:signature)
    expect { signature.update!(expires_at: 10.years.from_now) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { signature.destroy }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { described_class.where(id: signature.id).update_all(policy_version: 99) } # rubocop:disable Rails/SkipsModelValidations
      .to raise_error(ActiveRecord::StatementInvalid, /append-only/)
    expect { described_class.where(id: signature.id).delete_all }.to raise_error(ActiveRecord::StatementInvalid, /append-only/)
  end

  it "fige l'empreinte du texte signé ; le contenu d'une version signée ne se modifie plus" do
    policy = create(:policy, body_i18n: { "fr" => "Casque obligatoire" }, validity_days: 30)
    signature = create(:signature, policy: policy, locale: "fr")
    expect(signature.policy_sha256).to eq(policy.content_sha256("fr"))
    expect { policy.update!(body_i18n: { "fr" => "Casque facultatif" }) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { policy.update!(validity_days: 365) }.to raise_error(ActiveRecord::ReadOnlyRecord)
    expect { policy.reload.update!(active: false) }.not_to raise_error # l’activation seule reste possible
    expect(signature.reload).to be_intact
  end

  it "refuse une signature sans empreintes ni langue" do
    expect(build(:signature, policy_sha256: nil)).not_to be_valid
    expect(build(:signature, image_sha256: "x")).not_to be_valid
    expect(build(:signature, locale: "it")).not_to be_valid
  end
end
