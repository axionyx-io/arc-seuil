# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-04, KIO-04, KIO-12, ADM-11, V2-18 E5 (jamais de mise à jour pendant un visiteur ; décision
# d'Axionyx du 02/12 20h08 : un refus dû à un parcours changé ramène à l'accueil avec une phrase, jamais une relecture
# en plein parcours)
# Audit neutre du 26/11 (« borne non rafraîchie ») : après un changement du parcours d'un type, la borne
# déjà ouverte gardait l'ancien parcours ; l'arrivée d'un visiteur non annoncé était refusée par le serveur (422) et
# l'écran ne disait rien. Seul un rechargement de la page corrigeait.
RSpec.describe "Kiosque : parcours modifié pendant que la tablette est ouverte", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      VisitorType.where.not(key: "delivery").destroy_all
    end
  end

  # L'administrateur ajoute l'écran des consignes au parcours du livreur (autre poste, la tablette ne recharge pas).
  def add_safety_screen!
    with_tenant(acme) do
      type = VisitorType.find_by!(key: "delivery")
      type.update!(flow: type.flow.insert(type.flow.index("summary"), "safety"), safety_text_i18n: { "fr" => "Gilet jaune sur le quai." },
                   safety_frequency: "every")
    end
  end

  def walk_in_to_host_in_german
    fill_in "Vorname", with: "Lea"
    fill_in "Nachname", with: "Lieferant"
    click_button "Weiter"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
  end

  def walk_in_to_host
    click_button "Je n'ai pas de rendez-vous"
    fill_in "Prénom", with: "Léo"
    fill_in "Nom", with: "Livreur"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
  end

  it "reprend le nouveau parcours au battement suivant, une fois la tablette au repos, sans rechargement" do
    activate_kiosk(create(:kiosk, site: site))
    expect(page).to have_button("Je n'ai pas de rendez-vous")
    add_safety_screen!
    sleep 21 # tablette au repos : 20 s sans toucher (V2-18), sinon la version attend
    page.execute_script("window.dispatchEvent(new Event('online'))") # battement immédiat (sinon toutes les 30 s)
    sleep 1
    walk_in_to_host
    expect(page).to have_css("[data-testid='safety-text']", text: "Gilet jaune sur le quai.")
    expect(page).to have_no_css(".kiosk-error")
    click_button "J'ai pris connaissance des consignes"
    expect(page).to have_css("[data-testid='summary']")
    expect(with_tenant(acme) { CheckIn.sole.safety_viewed_at }).to be_present
  end

  it "parcours changé en pleine saisie : rien ne change sous le visiteur ; retour à l'accueil avec la phrase, puis le nouveau parcours" do
    activate_kiosk(create(:kiosk, site: site))
    click_button "Je n'ai pas de rendez-vous"
    add_safety_screen! # pendant la saisie : aucun battement n'a encore relu l'état
    fill_in "Prénom", with: "Léo"
    fill_in "Nom", with: "Livreur"
    click_button "Continuer"
    fill_in(find("#host-query")[:id], with: "Fav")
    click_button "David Favre"
    expect(page).to have_css("[data-testid='kiosk-updated']",
                             text: "La borne vient d'être mise à jour, merci de recommencer votre enregistrement.")
    expect(page).to have_button("Je n'ai pas de rendez-vous")
    expect(page).to have_no_css("[data-testid='safety-text']")
    expect(with_tenant(acme) { CheckIn.count }).to eq(0)
    walk_in_to_host # le visiteur recommence tout de suite : la nouvelle version est déjà là
    expect(page).to have_css("[data-testid='safety-text']", text: "Gilet jaune sur le quai.")
    click_button "J'ai pris connaissance des consignes"
    expect(page).to have_css("[data-testid='summary']")
    expect(with_tenant(acme) { CheckIn.count }).to eq(1)
  end

  # Recontrôle d'Axionyx (02/12 20h31, MAJEUR) : après le retour à l'accueil sur refus, l'écran restait en allemand
  # mais l'arrivée partait en français. Le visiteur garde sa langue, à l'écran ET au serveur.
  it "visiteur en allemand : la phrase en allemand, puis l'arrivée enregistrée en allemand" do
    activate_kiosk(create(:kiosk, site: site))
    sent = [] # langue que le serveur reçoit pour chaque envoi du parcours (arrivée et e-mails en dépendent)
    page.driver.with_playwright_page do |pw|
      pw.on("request", lambda { |req|
        sent << JSON.parse(req.post_data)["locale"] if req.method == "POST" && req.url.include?("/kiosk/") && req.post_data.to_s.start_with?("{")
      })
    end
    click_button "Deutsch"
    click_button "Ich habe keinen Termin"
    add_safety_screen!
    walk_in_to_host_in_german
    expect(page).to have_css("[data-testid='kiosk-updated']",
                             text: "Der Kiosk wurde soeben aktualisiert. Bitte beginnen Sie Ihre Anmeldung erneut.")
    click_button "Ich habe keinen Termin"
    walk_in_to_host_in_german
    click_button "Ich habe die Anweisungen zur Kenntnis genommen"
    expect(page).to have_css("[data-testid='summary']", text: "David Favre wurde über Ihre Ankunft informiert")
    expect(with_tenant(acme) { CheckIn.count }).to eq(1)
    expect(sent.compact.uniq).to eq([ "de" ]) # avant ET après le refus : jamais « fr » au serveur
  end
end
