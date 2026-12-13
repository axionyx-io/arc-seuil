# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : DISP-02, ADM-01, ADM-02. Le front rejoue UNE fois une
# écriture dont la réponse s'est perdue en route, seulement sur une liste blanche de chemins (app/frontend/lib/api.ts) :
# fiche du site en JSON sans Wi-Fi, entité. Preuve ici : deux envois identiques → même code, même état, UN seul effet
# (journal d'audit, notifications, e-mails, livraisons de webhook, travaux en file).
RSpec.describe "Rejeu d'une écriture dont la réponse s'est perdue (liste blanche)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:hq) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before { map_groups!(acme) }

  def effects
    with_tenant(acme) do
      { audit: AuditEvent.count, notifications: Notification.count, mails: ActionMailer::Base.deliveries.size,
        webhooks: WebhookDelivery.count }
    end.merge(jobs: SolidQueue::Job.count)
  end

  def twice(path, body)
    patch path, params: body, as: :json
    first = [ response.status, response.parsed_body, effects ]
    patch path, params: body, as: :json
    second = [ response.status, response.parsed_body, effects ]
    [ first, second ]
  end

  it "fiche du site (bâtiment et réglages, JSON sans Wi-Fi) : 2 envois → même code, même état, un seul effet" do
    sign_in("b.keller")
    before = effects
    body = { site: { name: "Acme — siège principal", address: "Rue de l'Exemple 2, 1000 Exempleville" },
             settings: { shared_registry: true, expected_only: true, texts: { welcome: { "fr" => "Bienvenue" } } } }
    first, second = twice("/app/admin/sites/#{hq.public_id}", body)
    expect([ first[0], second[0] ]).to eq([ 200, 200 ])
    expect(second[1]).to eq(first[1])
    expect(first[2][:audit]).to be > before[:audit] # le premier envoi est journalisé
    expect(second[2]).to eq(first[2]) # le second ne journalise, n'envoie ni ne met rien en file
  end

  it "entité (nom, couleurs, double authentification) : 2 envois → même code, même état, un seul effet" do
    sign_in("b.keller")
    # Administrateur déjà enrôlé : il garde sa session en exigeant la 2FA (non enrôlé, elle est fermée et l'enrôlement
    # l'attend : un second envoi mène alors à l'enrôlement, sans autre effet).
    Authentication::Totp.enroll!(User.find_by!(login: "b.keller"), ROTP::Base32.random)
    before = effects
    body = { tenant: { name: "Acme Horlogerie SA", colors: { primary: "#1A8073" }, two_factor_required: true } }
    first, second = twice("/app/admin/tenant", body)
    expect([ first[0], second[0] ]).to eq([ 200, 200 ])
    expect(second[1]).to eq(first[1])
    expect(first[2][:audit]).to be > before[:audit]
    expect(second[2]).to eq(first[2])
  end

  # Témoin : la même mesure voit l'effet doublé d'une route EXCLUE du rejeu (bloc Wi-Fi, journalisé à chaque envoi).
  it "témoin : la fiche du site AVEC le Wi-Fi journalise à chaque envoi, d'où son exclusion du rejeu" do
    sign_in("b.keller")
    first, second = twice("/app/admin/sites/#{hq.public_id}", { wifi: { ssid: "Acme-Invites", passphrase: "" } })
    expect([ first[0], second[0] ]).to eq([ 200, 200 ])
    expect(second[2][:audit]).to eq(first[2][:audit] + 1)
  end
end
