# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-12, ADM-04 ; geste réel du lot 3 sur 09c653d7 : un texte
# saisi et pas encore enregistré était PERDU au clic « Envoyer la vidéo » (le formulaire était rechargé depuis le
# serveur). Envoyer ou retirer la vidéo ne touche que la vidéo : la saisie en cours reste.
RSpec.describe "Types de visiteur : envoyer la vidéo garde la saisie en cours", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "contractor") } }
  let(:video) { Rails.root.join("spec/fixtures/files/consignes_2s.mp4") }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
  end

  it "le texte saisi non enregistré reste après l'envoi puis le retrait de la vidéo" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/visitor_types/#{type.public_id}"
    editor = find("[data-testid=rich-safety_text] .ProseMirror")
    editor.click
    editor.send_keys("Gilet jaune et casque, saisis sans enregistrer.") # éditeur riche (V2 point 15)
    attach_file "safety-video", video, make_visible: true
    click_button "Envoyer la vidéo"
    expect(page).to have_css("[data-testid=safety-video-present]")
    expect(find("[data-testid=rich-safety_text] .ProseMirror").text).to eq("Gilet jaune et casque, saisis sans enregistrer.")
    within("[data-testid=safety-video-present]") { click_button "Retirer" }
    expect(page).to have_no_css("[data-testid=safety-video-present]")
    expect(find("[data-testid=rich-safety_text] .ProseMirror").text).to eq("Gilet jaune et casque, saisis sans enregistrer.")
    expect(with_tenant(acme) { type.reload.safety_text_i18n.to_h["fr"] }).not_to eq("Gilet jaune et casque, saisis sans enregistrer.") # rien d'enregistré
  end

  # Regeste de b9a5938b (Axionyx, 03/12 00h06, mineur) : après un envoi, rechoisir le MÊME fichier ne
  # reproposait pas « Envoyer la vidéo » (le champ gardait le fichier, aucun changement). Le champ est vidé après l'envoi.
  it "après un envoi, rechoisir le même fichier repropose « Envoyer la vidéo »" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/visitor_types/#{type.public_id}"
    attach_file "safety-video", video, make_visible: true
    click_button "Envoyer la vidéo"
    expect(page).to have_css("[data-testid=safety-video-present]")
    expect(page).to have_no_button("Envoyer la vidéo")
    # Un vrai navigateur n'émet « change » que si la valeur du champ change : elle doit être vide après l'envoi (le
    # pilote de test, lui, émet « change » même pour un fichier identique).
    expect(page.evaluate_script("document.getElementById('safety-video').value")).to eq("")
    expect(find("#safety-video", visible: :all).find(:xpath, "..").find("[data-testid=file-input-name]")).to have_no_text("consignes_2s.mp4")
    attach_file "safety-video", video, make_visible: true
    expect(page).to have_button("Envoyer la vidéo")
  end
end
