# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-06. Contrôle d'Axionyx du 28/11 (19h48) : « Accès Wi-Fi émis », « Envoi mis en
# file », « Accès Wi-Fi en échec » écrits par un job sans acteur s'affichaient « — ». Sans acteur, Seuil::Audit.record
# écrit l'acteur système « system » (nommé « Système » à l'écran) ; un compte, une borne restent eux-mêmes.
RSpec.describe Seuil::Audit do
  let(:acme) { create(:tenant, :acme) }

  it "écrit l'acteur système quand aucun acteur n'est connu (job, tâche de fond)" do
    with_tenant(acme) do
      described_class.record("wifi.failed", after: { "reason" => "quota" })
      described_class.record("notification.queued", actor: nil, after: { "template" => "visitor_mailer.wifi" })
      described_class.record("settings.changed", actor: "console")
    end
    expect(with_tenant(acme) { AuditEvent.order(:id).pluck(:actor_label) }).to eq(%w[system system console])
  end
end
