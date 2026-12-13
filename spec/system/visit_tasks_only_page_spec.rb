# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-11, VIS-05, NOT-07, V2-7, V2-9, remarque 1 du 2e contrôle au geste du lot B
# (confirmée par Axionyx) : la page du visiteur dit ce qui lui est vraiment demandé.
# - Signature à l'avance coupée, tâches à confirmer : titre « Confirmer vos tâches avant la venue », jamais « Signature du
#   règlement », et jamais « Aucun règlement à signer : tout est en ordre » (FR/DE/EN) ;
# - page des SMS d'une visite sans rappel (le jour même) : titre « Accès Wi-Fi par SMS », sans parler du rappel (P5).
RSpec.describe "Page du visiteur : titre selon ce qui est demandé", :roles, type: :system do
  let(:acme) { create(:tenant, :acme, policy_presign: false) }
  let(:site) { create(:site, tenants: [ acme ]) }

  def participation(type_key:, at:)
    with_tenant(acme) do
      VisitorType.install_defaults!
      create(:policy, kind: "safety", version: 1, active: true, title_i18n: { "fr" => "Sécurité du site" })
      visit = create(:visit, site: site, visitor_type: VisitorType.find_by!(key: type_key), scheduled_at: at, host_user: create(:user, name: "David Favre"))
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Paul", last_name: "Ouvrier", email: "p@ex.ch"))
    end
  end

  it "tâches seules : titre « tâches », ni règlement ni « tout est en ordre » (FR/DE/EN)" do
    invited = participation(type_key: "contractor", at: 2.days.from_now)
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sign").last }
    { "fr" => "Confirmer vos tâches avant la venue", "de" => "Ihre Aufgaben vor dem Besuch bestätigen",
      "en" => "Confirm your tasks before the visit" }.each do |locale, title|
      visit "/visit/#{token}?locale=#{locale}"
      expect(page).to have_css("h2", text: title)
      expect(page).to have_css("[data-testid='guest-tasks']")
      expect(page).to have_no_css("[data-testid='nothing-to-sign']")
      expect(page).to have_no_content("Sécurité du site")
    end
  end

  it "SMS pour une visite du jour même : titre « Accès Wi-Fi par SMS », sans rappel", :midday do
    invited = participation(type_key: "visitor", at: 3.hours.from_now)
    token = with_tenant(acme) { VisitLink.issue!(visit: invited.visit, visitor: invited.visitor, purpose: "sms").last }
    visit "/visit/#{token}?locale=fr"
    expect(page).to have_css("h2", text: "Accès Wi-Fi par SMS")
    expect(page).to have_no_content("rappel")
  end
end
