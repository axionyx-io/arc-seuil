# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-12 (règles de rétention et de purge par type de donnée et par entité), RGPD-01 (durée de
# conservation par type de donnée), RGPD-02 (purge journalisée). Parcours d'interface : écran « Conservation des
# données » → durée saisie (et refusée hors bornes) → aperçu qui change → « Purger maintenant » → « en cours » → job
# réellement mis en file, exécuté avec ses arguments → « terminée » et aperçu rafraîchi sans recharger → visite échue
# supprimée, visite récente gardée.
RSpec.describe "Parcours : conservation des données et purge (ADM-12, RGPD-01)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      RetentionRule.install_defaults!(acme)
      create(:visit, site: site, scheduled_at: 40.days.ago, status: "left")
      create(:visit, site: site, scheduled_at: 5.days.ago, status: "left")
    end
  end

  def rule_row(type) = find("[data-testid='retention-rules'] tr[data-rule='#{type}']")

  it "fixe la durée des visites dans ses bornes, voit l'aperçu, purge et ne garde que la visite récente" do
    sign_in_through_ui("b.keller")
    within("nav.sidebar") { click_link "Conservation des données" }
    within("[data-testid='retention-preview']") { expect(page).to have_content("Visites supprimées : 0") }

    within(rule_row("visits")) do
      find("input[aria-label='Durée de conservation : Visites et passages']").set("10")
      click_button "Enregistrer"
    end
    # 10 < 30 : le navigateur bloque l'envoi (bornes min/max du champ, message natif) ; le serveur refuse aussi
    # (spec/requests/app/admin/retention_rules_spec.rb).
    expect(page.evaluate_script("document.querySelector('input[name=days_visits]').validationMessage")).to be_present
    expect(with_tenant(acme) { RetentionRule.find_by!(data_type: "visits").days }).to eq(365)

    within(rule_row("visits")) do
      find("input[aria-label='Durée de conservation : Visites et passages']").set("30")
      click_button "Enregistrer"
    end
    within("[data-testid='retention-preview']") { expect(page).to have_content("Visites supprimées : 1") }
    expect(with_tenant(acme) { RetentionRule.find_by!(data_type: "visits").days }).to eq(30)

    accept_confirm { click_button "Purger maintenant" }
    # Retour visible et aperçu rafraîchi sans recharger (audit de recette du 17/11).
    expect(page).to have_css("[data-testid='purge-running']", text: "en cours")
    expect(page).to have_button("Purger maintenant", disabled: true)
    job = SolidQueue::Job.find_by!(class_name: "RetentionPurgeJob")
    ActiveJob::Base.execute(job.arguments) # comme le ferait le worker, avec les arguments mis en file par l'écran
    expect(page).to have_css("[role='status']", text: "Purge terminée", wait: 10)
    within("[data-testid='retention-preview']") { expect(page).to have_content("Visites supprimées : 0") }
    expect(with_tenant(acme) { Visit.pluck(:scheduled_at).map { |at| (Time.current - at).round / 1.day } }).to eq([ 5 ])
    # Deux traces : la demande depuis l'écran (l'administrateur), puis l'exécution par le job (« retention »).
    expect(with_tenant(acme) { AuditEvent.where(action: "purge.executed").order(:id).pluck(:actor_label) }).to eq(%w[b.keller retention])
  end
end
