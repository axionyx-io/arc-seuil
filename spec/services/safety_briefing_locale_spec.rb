# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12, V2-14 (revue de l'essai d'assemblage par Axionyx, ess-m1, tranché par Axionyx le 07/12
# 22h00). Règle du lot 3 : les consignes sont « présentes » seulement s'il existe un texte (publié, sinon direct) dans la
# langue du visiteur OU dans la langue par défaut, ou une vidéo. Un texte dans une seule AUTRE langue ne donne jamais une
# étape « consignes » vide.
RSpec.describe SafetyBriefing do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:site_tenant) { site.site_tenant_for(acme) }
  let!(:visitor_type) do # créé AVANT toute publication : un type né après n'a pas de consigne publiée (règle du lot 3)
    with_tenant(acme) do
      create(:visitor_type, flow: %w[identity host form safety summary], safety_frequency: "every",
                            safety_text_i18n: { "de" => "Helm tragen." })
    end
  end

  it "texte dans une seule autre langue (ni celle du visiteur ni celle par défaut) : rien à montrer, non dues" do
    with_tenant(acme) do
      I18n.with_locale(:en) do
        expect(described_class.content?(visitor_type, site_tenant)).to be(false)
        expect(described_class.due?(visitor_type, nil, site_tenant: site_tenant)).to be(false)
      end
      I18n.with_locale(:de) { expect(described_class.content?(visitor_type, site_tenant)).to be(true) }
    end
  end

  it "même règle sur la version PUBLIÉE (part « texts »)" do
    with_tenant(acme) do
      KioskPublication.publish!(site_tenant, author: nil)
      I18n.with_locale(:en) { expect(described_class.content?(visitor_type, site_tenant)).to be(false) }
      I18n.with_locale(:de) { expect(described_class.content?(visitor_type, site_tenant)).to be(true) }
    end
  end

  it "texte dans la langue par défaut seulement : présent pour un visiteur d'une autre langue (repli)" do
    with_tenant(acme) do
      visitor_type.update!(safety_text_i18n: { "fr" => "Casque obligatoire." })
      I18n.with_locale(:en) { expect(described_class.content?(visitor_type, site_tenant)).to be(true) }
    end
  end
end
