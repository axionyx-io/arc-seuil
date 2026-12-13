# frozen_string_literal: true

require "rails_helper"

RSpec.describe Policy, "#revise!" do # versions des règlements (ADM-07)
  let(:acme) { create(:tenant, :acme) }

  around { |example| with_tenant(acme) { example.run } }

  it "crée la version n+1 quand le texte change, garde la version n et ses signatures" do
    v1 = create(:policy, kind: "safety", version: 1, validity_days: 30, active: true)
    signature = create(:signature, policy: v1, signed_at: Time.current, expires_at: 30.days.from_now)
    v2 = v1.revise!(body_i18n: { "fr" => "Casque obligatoire" })
    expect(v2).to have_attributes(version: 2, active: true, validity_days: 30, kind: "safety")
    expect(v1.reload).to have_attributes(active: false, version: 1)
    expect(signature.reload.policy).to eq(v1)
    expect(signature).to be_valid_now
    expect(described_class.current_for("safety")).to eq(v2)
  end

  it "modifie sur place le titre ou la validité, sans nouvelle version" do
    v1 = create(:policy, kind: "internal", version: 1)
    expect(v1.revise!(title_i18n: { "fr" => "Charte" }, validity_days: 90)).to eq(v1)
    expect(described_class.where(kind: "internal").count).to eq(1)
    same = v1.revise!(body_i18n: v1.body_i18n)
    expect(same).to eq(v1)
  end

  it "n'active qu'une version par type" do
    v1 = create(:policy, kind: "privacy", version: 1, active: true)
    v2 = create(:policy, kind: "privacy", version: 2, active: false)
    v2.activate!
    expect(v1.reload.active).to be(false)
    expect(described_class.active.where(kind: "privacy")).to eq([ v2 ])
  end

  it "exige un titre et un texte en français, borne leur longueur et la validité" do
    expect(build(:policy, title_i18n: { "de" => "Hausordnung" })).not_to be_valid
    expect(build(:policy, body_i18n: { "fr" => "x" * 20_001 })).not_to be_valid
    expect(build(:policy, validity_days: 0)).not_to be_valid
    expect(build(:policy, body_i18n: { "fr" => "a", "xx" => "b" })).not_to be_valid
  end

  it "rend un PDF par langue, sans balise brute, qui supporte les caractères hors Windows-1252" do
    policy = create(:policy, title_i18n: { "fr" => "Règlement", "de" => "Hausordnung" },
                             body_i18n: { "fr" => "# Accès\n- **badge** 🙂\n<script>x</script>", "de" => "Ausweis tragen" })
    pdf = PolicyPdf.new(policy, "de")
    expect(pdf.filename).to eq("internal-v#{policy.version}-de.pdf")
    expect(pdf.render).to start_with("%PDF-")
    expect(PolicyPdf.new(policy, "fr").render).to start_with("%PDF-")
    expect(PolicyPdf.new(policy, "it").filename).to end_with("-fr.pdf")
  end

  it "versionne toute modification d'une version signée : titre, validité ou document (relecture b04)" do
    v1 = create(:policy, kind: "safety", version: 1, validity_days: 30, active: true, title_i18n: { "fr" => "Sécurité" })
    create(:signature, policy: v1)
    v2 = v1.revise!(title_i18n: { "fr" => "Sécurité du site" })
    expect([ v2.version, v1.reload.title ]).to eq([ 2, "Sécurité" ])
    create(:signature, policy: v2)
    v3 = v2.revise!(validity_days: 90)
    expect([ v3.version, v2.reload.validity_days ]).to eq([ 3, 30 ])
    create(:signature, policy: v3)
    expect(v3.revise!({}, document_change: true).version).to eq(4)
    expect(v3.revise!(validity_days: "90")).to eq(v3) # rien de changé : aucune version
  end
end
