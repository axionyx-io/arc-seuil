# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-03, V2-7, décision d'Axionyx du 02/12 (carte d'intégration 23h40) : l'invitation
# et la tablette lisent le texte de confidentialité par UN SEUL accesseur, PrivacyNotice.published_text, branché par le
# lot 3 sur la part « texts » PUBLIÉE du site (décision 23h40 (4)) ; aucun autre lecteur de privacy_text dans app/ (hors
# validation, administration et la part elle-même, qui fige le brouillon à la publication).
RSpec.describe PrivacyNotice, :roles, type: :request do
  let(:acme) { create(:tenant, :acme, internal_install: true, privacy_text: { "fr" => "Vos données restent chez Acme SA." }) }
  let(:site) { create(:site, tenants: [ acme ]) }

  it "rend le texte de la langue demandée, sinon celui de la langue par défaut de l'entité" do
    expect([ described_class.published_text(acme, "fr"), described_class.published_text(acme, "de") ]).to eq([ "Vos données restent chez Acme SA." ] * 2)
  end

  it "l'invitation (installation interne) et la tablette passent par l'accesseur" do
    allow(described_class).to receive(:published_text).and_call_original
    participation = with_tenant(acme) do
      type = VisitorType.install_defaults!.first
      create(:visit_visitor, visit: create(:visit, site: site, visitor_type: type, scheduled_at: 3.days.from_now), visitor: create(:visitor, email: "m@x.example"))
    end
    mail = with_tenant(acme) { VisitorMailer.with(visit_visitor: participation).invitation.message }
    expect(mail.text_part.decoded).to include("Vos données restent chez Acme SA.")
    expect(described_class).to have_received(:published_text).with(acme, :fr, site_tenant: site.site_tenant_for(acme))
    kiosk = create(:kiosk, site: site)
    post "/kiosk/activate", params: { code: kiosk.issue_activation_code! }
    get "/kiosk/state", headers: { "Accept" => "application/json" }
    expect(response.parsed_body["tenants"].sole["privacy"]).to include("fr" => "Vos données restent chez Acme SA.")
    expect(described_class).to have_received(:published_text).with(acme, "fr", site_tenant: site.site_tenant_for(acme), release: anything)
  end

  it "aucun autre lecteur de privacy_text dans app/ (hors accesseur, validation du modèle, écran d'administration)" do
    allowed = %w[app/services/privacy_notice.rb app/services/texts_part.rb app/models/tenant.rb app/controllers/app/admin/tenants_controller.rb]
    readers = Rails.root.glob("app/**/*.{rb,erb}").map { |path| path.relative_path_from(Rails.root).to_s }
                   .select { |path| File.read(path).include?("privacy_text") } - allowed
    expect(readers).to eq([])
  end
end
