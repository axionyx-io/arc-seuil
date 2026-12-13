# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SECU-01, RGPD-02, KIO-03, V2-2, V2-3 (Axionyx 02/12 : « par adresse e-mail, pas par nom et prénom ») ;
# socle commun des points 2, 3 et du départ. Le courriel reste chiffré de façon non déterministe ; une empreinte HMAC-SHA256
# du courriel normalisé (espaces et casse ignorés), clé dérivée de secret_key_base par le générateur de clés de
# l'application (jamais un SHA-256 nu, devinable), permet de retrouver une fiche par e-mail exact. Tenue à jour à chaque
# enregistrement, effacée avec le courriel (anonymisation de la purge de conservation et effacement RGPD-04).
RSpec.describe Visitor do
  let(:acme) { create(:tenant, :acme) }

  it "est l'empreinte HMAC du courriel normalisé, jamais le courriel ni son SHA-256 nu" do
    visitor = with_tenant(acme) { create(:visitor, last_name: "Exempla", email: "Camille.Exempla@Exemple.CH") }
    expected = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.key_generator.generate_key("seuil-visitor-email-digest", 32),
                                       "camille.exempla@exemple.ch")
    expect(visitor.email_digest).to eq(expected)
    expect(visitor.email_digest).not_to eq(Digest::SHA256.hexdigest("camille.exempla@exemple.ch"))
    expect(described_class.email_digest_for("CAMILLE.EXEMPLA@exemple.ch")).to eq(expected)
    raw = ActiveRecord::Base.connection.select_value("SELECT email_digest FROM visitors WHERE id = #{visitor.id}")
    expect(raw).to eq(expected)
    expect(described_class.email_digest_for(" ")).to be_nil
  end

  it "suit le courriel à chaque enregistrement et disparaît avec lui" do
    visitor = with_tenant(acme) { create(:visitor, last_name: "Exempla", email: "c.exempla@exemple.ch") }
    with_tenant(acme) { visitor.update!(email: "camille@exemple.ch") }
    expect(visitor.reload.email_digest).to eq(described_class.email_digest_for("camille@exemple.ch"))
    with_tenant(acme) { visitor.update!(email: nil) }
    expect(visitor.reload.email_digest).to be_nil
  end

  it "est effacé par l'anonymisation de la purge de conservation (RGPD-02), avec la civilité" do
    visitor = with_tenant(acme) { create(:visitor, last_name: "Exempla", email: "c.exempla@exemple.ch", salutation: "ms") }
    with_tenant(acme) { RetentionPurge.new.send(:anonymize_visitor!, visitor) }
    visitor.reload
    expect([ visitor.email, visitor.email_digest, visitor.salutation ]).to eq([ nil, nil, nil ])
  end

  it "rétro-remplit les fiches existantes (migration réversible)" do
    visitor = with_tenant(acme) { create(:visitor, last_name: "Exempla", email: "c.exempla@exemple.ch") }
    with_tenant(acme) { described_class.where(id: visitor.id).update_all(email_digest: nil) } # rubocop:disable Rails/SkipsModelValidations
    require Rails.root.join("db/migrate/20261202110001_add_email_digest_and_salutation_to_visitors.rb")
    AddEmailDigestAndSalutationToVisitors.new.backfill_email_digests!
    expect(visitor.reload.email_digest).to eq(described_class.email_digest_for("c.exempla@exemple.ch"))
  end
end
