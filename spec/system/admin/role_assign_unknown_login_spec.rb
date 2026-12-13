# frozen_string_literal: true

# Exigences couvertes : ADM-09, §7.5 (messages d'erreur lisibles) ; défaut relevé au geste réel du lot C de la V2 :
# dans « Rôles », attribuer un rôle à un identifiant INCONNU affichait « Une erreur est
# survenue. » (réponse 404). Le message dit désormais « introuvable », comme partout ailleurs (common.not_found, la fiche
# d'une visite), en FR, DE et EN, sans dire si le compte existe dans une autre entité ; rien n'est attribué.
require "rails_helper"

RSpec.describe "Rôles : attribution à un identifiant inconnu (ADM-09)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
  end

  %w[fr de en].each do |locale|
    it "dit « introuvable » en #{locale} et n'attribue rien" do
      expected = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("common", "not_found")
      sign_in_through_ui("b.keller")
      expect(page).to have_css("main", wait: 15)
      visit "/app?locale=#{locale}#/admin/roles"
      within("[data-testid='assign-form']") do
        find("input[name='login']").fill_in(with: "personne.inconnue")
        find("select[name='role']").find("option[value='reception']").select_option
        find("button[type='submit']").click
      end
      expect(page).to have_css("[data-testid='action-feedback-error']", text: expected)
      expect(User.find_by(login: "personne.inconnue")).to be_nil
    end
  end
end
