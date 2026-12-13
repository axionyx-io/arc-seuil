# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-02. Lot du 11/12 (revue de code 16h42, Axionyx 16h44) : une ancienne fiche au nom impossible à comparer
# (sans lettre ni chiffre) n'avale jamais les alertes déjà trouvées : la sécurité est prévenue (correspondances ET alerte
# « uncheckable », sans nom au journal), PUIS le contrôle échoue.
RSpec.describe WatchlistCheck do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, tenants: [ acme ]) }

  around { |example| with_tenant(acme) { example.run } }

  before { allow(WatchlistNotifyJob).to receive(:perform_later) }

  # Fiche antérieure à la validation du nom : écrite en colonnes.
  def legacy_visitor = create(:visitor, first_name: "x", last_name: "Ancien").tap { |v| v.update_columns(first_name: nil, last_name: "---", name_normalized: "") } # rubocop:disable Rails/SkipsModelValidations

  it "à la pré-annonce : alerte de l'interdit ET alerte « nom impossible à comparer », avis envoyé, puis échec" do
    create(:watchlist_entry, first_name: "Ivan", last_name: "Interdit", kind: "banned")
    visit = create(:visit, site: hall)
    create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Ivan", last_name: "Interdit"))
    create(:visit_visitor, visit: visit, visitor: legacy_visitor)
    expect { described_class.visit!(visit) }.to raise_error(described_class::UncheckableName)
    expect(WatchlistNotifyJob).to have_received(:perform_later).with(2, true, "visit").once
    expect(WatchlistAlert.order(:id).map { |a| [ a.match_kind, a.entry_kind ] }).to eq([ %w[strict banned], %w[uncheckable banned] ])
    audit = AuditEvent.where(action: "watchlist_alert.raised").order(:id).last
    expect(audit.after_data).to include("match" => "uncheckable")
    expect(audit.after.to_s).not_to include("---", "Ancien")
    expect { described_class.visit!(visit) }.to raise_error(described_class::UncheckableName) # rejoué : pas de doublon
    expect(WatchlistAlert.count).to eq(2)
  end

  it "à l'arrivée : alerte « nom impossible à comparer » et avis, puis échec (badge retenu par l'appelant)" do
    visitor = legacy_visitor
    check_in = create(:check_in, visit: create(:visit, site: hall), visitor: visitor, site: hall)
    expect { described_class.arrival!(check_in) }.to raise_error(described_class::UncheckableName)
    expect(WatchlistNotifyJob).to have_received(:perform_later).with(1, false, "arrival").once
    expect(WatchlistAlert.sole).to have_attributes(match_kind: "uncheckable", check_in_id: check_in.id, watchlist_entry_id: nil)
  end

  # Texte de l'e-mail : jamais « personne interdite » ni « badge retenu » pour un nom non comparé à la
  # pré-annonce ; à l'arrivée, badge et Wi-Fi retenus ; en FR, DE et EN.
  it "dit, selon le moment, ce qu'un nom impossible à comparer veut dire, sans nom" do
    texts = { "fr" => [ "le contrôle sera refait à l'arrivée", "badge automatique et accès Wi-Fi sont retenus" ],
              "de" => [ "bei der Ankunft wiederholt", "WLAN-Zugang werden zurückgehalten" ],
              "en" => [ "repeated on arrival", "badge and Wi-Fi access are held" ] }
    texts.each do |locale, (visit_text, arrival_text)|
      I18n.with_locale(locale) do
        visit_mail = SecurityMailer.with(tenant: acme, count: 1, banned: false, uncheckable: "visit").watchlist_alert
        arrival_mail = SecurityMailer.with(tenant: acme, count: 1, banned: false, uncheckable: "arrival").watchlist_alert
        expect(visit_mail.text_part.decoded).to include(visit_text)
        expect(visit_mail.text_part.decoded).not_to include(I18n.t("security_mailer.watchlist_alert.banned"))
        expect(arrival_mail.html_part.decoded).to include(CGI.escapeHTML(arrival_text))
      end
    end
  end
end
