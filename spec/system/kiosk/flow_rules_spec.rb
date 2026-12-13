# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-14 : la même tablette, deux réponses, deux parcours ; l'administrateur règle l'aiguillage
# dans le Studio de la tablette (V2-14) et le publie, et le kiosque le suit (règlement sauté pour le visiteur accompagné).
RSpec.describe "Parcours conditionnel au kiosque (ADM-14)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "visitor").destroy_all
      create(:policy, kind: "internal", version: 1, active: true, validity_days: 365)
      create(:form_field, visitor_type: VisitorType.find_by!(key: "visitor"), key: "accompagne", kind: "boolean",
                          label_i18n: { "fr" => "Mon hôte m'accompagne pendant toute la visite" })
    end
  end

  def add_rule_through_admin
    sign_in_through_ui("b.keller")
    open_studio_journey("Visiteur")
    choose_station("Document à signer")
    find("[data-testid='journey-remove']").click
    choose_station("Formulaire")
    add_journey_step("Aiguillage (selon une réponse)")
    within("[data-testid='journey-inspector']") do
      select "Mon hôte m'accompagne pendant toute la visite", from: "Question ou fait qui choisit la voie"
      select "Oui", from: "Valeur de la voie 1"
    end
    choose_station("Sinon")
    add_journey_step("Document à signer")
    save_and_publish_journey
    document = with_tenant(acme) { Journey::Published.for(VisitorType.find_by!(key: "visitor"), site_tenant: site.site_tenant_for(acme)).document }
    paths = [ true, false ].map { |answer| Journey::Path.for(document, answers: { "accompagne" => answer }) }
    expect(paths).to eq([ %w[identity host form summary], %w[identity host form policy summary] ])
  end

  def activate_kiosk
    code = create(:kiosk, site: site).issue_activation_code!
    visit "/kiosk"
    fill_in "code", with: code
    click_button "Activer"
  end

  def walk_in(accompanied:)
    visit "/kiosk" # accueil de la tablette activée : saisie précédente effacée (KIO-08)
    click_button "Je n'ai pas de rendez-vous"
    fill_in "Prénom", with: "Léa"
    fill_in "Nom", with: accompanied ? "Accompagnée" : "Seule"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
    check "Mon hôte m'accompagne pendant toute la visite" if accompanied
    click_button "Continuer"
  end

  it "règle la règle dans l'administration, puis saute le règlement pour la seule réponse prévue" do
    add_rule_through_admin
    activate_kiosk
    walk_in(accompanied: true)
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    expect(page).to have_no_css("[data-testid='policy-text']")

    walk_in(accompanied: false)
    expect(page).to have_css("[data-testid='policy-text']")
    expect(with_tenant(acme) { CheckIn.pluck(:skipped_screens) }).to eq([ [ "policy" ] ])
  end
end
