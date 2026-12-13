# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ACC-01 (WCAG 3.3.1), KIO-12. Démo 272f0f55 (relecture2 08/12 17h53, Axionyx 18h53) : une vidéo
# de sécurité refusée (422 fields.video « Type de fichier non accepté. ») s'affichait « Une erreur est survenue. ».
# Lot après livraison : aria-describedby du champ désigne le MESSAGE (relecture2 08/12 19h17 et
# 21h46 : seulement le nom du fichier) ; revue ap-m4 (revue de code ba07fed1) : l'échec d'un RETRAIT ne marque pas le champ.
RSpec.describe "Types de visiteur : vidéo de sécurité refusée, message du serveur à côté du champ", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "contractor") } }

  before do
    map_groups!(acme)
    create(:site, name: "Acme — siège", tenants: [ acme ])
  end

  it "un fichier qui n'est pas une vidéo MP4 : texte du serveur, champ marqué, jamais le message générique" do
    sign_in_through_ui("b.keller")
    visit "/app#/admin/visitor_types/#{type.public_id}"
    attach_file "safety-video", Rails.root.join("spec/fixtures/files/groupe.csv"), make_visible: true
    click_button "Envoyer la vidéo"
    expect(page).to have_css("[data-testid='action-feedback-error']", text: "Type de fichier non accepté.", wait: 10)
    expect(page).to have_no_text("Une erreur est survenue")
    expect(page).to have_css("#safety-video[aria-invalid='true']", visible: :all)
    ids = find("#safety-video", visible: :all)["aria-describedby"].to_s.split
    expect(ids.first).to eq("safety-video-error")
    expect(find("##{ids.first}")).to have_text("Type de fichier non accepté.")
    expect(ids.map { |id| find("##{id}", visible: :all).text(:all) }.last).to eq("groupe.csv") # le nom du fichier ensuite
  end

  it "un retrait qui échoue est dit, sans marquer le champ d'envoi (ap-m4)" do
    with_tenant(acme) do
      type.safety_video.attach(io: Rails.root.join("spec/fixtures/files/consignes_2s.mp4").open, filename: "consignes.mp4",
                               content_type: "video/mp4")
    end
    sign_in_through_ui("b.keller")
    visit "/app#/admin/visitor_types/#{type.public_id}"
    expect(page).to have_css("[data-testid='safety-video-present']", wait: 10)
    allow_any_instance_of(VisitorTypePolicy).to receive(:update?).and_return(false) # rubocop:disable RSpec/AnyInstance
    within("[data-testid='safety-video-present']") { click_button "Retirer" }
    expect(page).to have_css("[data-testid='action-feedback-error']", wait: 10)
    expect(page).to have_css("[data-testid='safety-video-present']") # rien retiré
    expect(page).to have_no_css("#safety-video[aria-invalid]", visible: :all)
    expect(find("#safety-video", visible: :all)["aria-describedby"].to_s).not_to include("safety-video-error")
  end
end
