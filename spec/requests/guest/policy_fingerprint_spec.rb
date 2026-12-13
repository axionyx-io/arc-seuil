# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-05, KIO-05, ADM-13, V2-Qf (Axionyx 02/12, défaut relevé par Axionyx).
# L'empreinte d'une signature par lien est celle du texte RÉELLEMENT affiché au visiteur. Cas révélateur : le
# règlement a un TITRE dans la langue du visiteur (EN) mais pas de CORPS ; la page affiche alors titre et corps de la
# langue de repli (FR) et la signature porte « fr ». L'empreinte doit être celle du texte FR affiché (titre FR compris),
# et Signature#intact? doit le confirmer ; avant correction, l'empreinte mêlait le titre EN jamais affiché.
RSpec.describe "Empreinte de la signature par lien : texte affiché (Qf)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let!(:safety) do
    with_tenant(acme) do
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité", "en" => "Safety" },
                      body_i18n: { "fr" => "Casque **obligatoire**" })
    end
  end
  let(:invited) do
    with_tenant(acme) do
      visit = create(:visit, site: site, visitor_type: visitor_type, scheduled_at: 2.days.from_now)
      create(:visit_visitor, visit: visit, locale: "en",
                             visitor: create(:visitor, first_name: "Ann", last_name: "Lee", email: "ann@lee.example"))
    end
  end
  let(:png) { "data:image/png;base64,#{Base64.strict_encode64(signature_png)}" }

  it "affiche le texte de repli FR, et la signature porte l'empreinte de CE texte (intact?)" do
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign") }.last
    get "/visit/#{token}"
    shown = JSON.parse(Nokogiri::HTML5(response.body).at_css("#visit")["data-context"])["policies"].sole
    expect(shown).to include("title" => "Sécurité", "locale" => "fr", "fallback" => true)

    post "/visit/#{token}/signatures", params: { signature: png, policies: [ { id: safety.public_id, version: 1 } ] }
    expect(response).to have_http_status(:created)
    with_tenant(acme) do
      signature = Signature.sole
      displayed = Digest::SHA256.hexdigest(JSON.generate([ "safety", 1, shown["title"], safety.body("fr"), safety.validity_days ]))
      expect(signature.locale).to eq("fr")
      expect(signature.policy_sha256).to eq(displayed)
      expect(signature.policy_sha256).not_to eq(safety.content_sha256("en")) # titre EN jamais affiché
      expect(signature.intact?).to be(true)
    end
  end

  it "au kiosque, l'empreinte reste celle de la langue du parcours, cohérente avec intact?" do
    visitor = with_tenant(acme) { create(:visitor, first_name: "Bo", last_name: "Ek", email: "bo@ek.example") }
    with_tenant(acme) do
      signing = PolicySigning.new(site_tenant: site.site_tenant_for(acme), visitor_for_dispense: visitor, image: png,
                                  accepted: [ { "id" => safety.public_id, "version" => 1 } ], locale: "en")
      signature = signing.record!(visitor: visitor).sole
      expect([ signature.locale, signature.policy_sha256 ]).to eq([ "en", safety.content_sha256("en") ])
      expect(signature.intact?).to be(true)
    end
  end
end
