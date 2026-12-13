# frozen_string_literal: true

require "rails_helper"

# Passe Safari (WebKit), BLOQUANT navigateurs (DECISIONS 23h37 : Échap annule partout ; en WebKit, une fermeture lisait
# returnValue) : sur la fiche d'un type dont le brouillon de parcours porte un travail (revue E6 M1), appliquer un modèle
# ouvre la confirmation « remplacer le parcours ». Échap la ferme SANS rien appliquer : brouillon (document et sha256 en
# base) et type inchangés, aucune requête d'application partie. « Remplacer » applique le modèle et son parcours.
# SEUIL_WEBKIT_PASS_ENGINE=chromium rejoue les mêmes gestes dans Chromium (pilote ipad_webkit_landscape).
# Exigences couvertes : ADM-15, V2-14 (E6, revue M1), CDC §7.5 (clavier : Échap ferme un panneau, FocusPanel).
RSpec.describe "Passe Safari (WebKit) : Échap annule le remplacement du parcours par un modèle", :roles, :webkit, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:contractor) do
    with_tenant(acme) { VisitorType.find_by!(key: "contractor").tap { |type| create(:form_field, visitor_type: type, key: "hauteur", kind: "boolean") } }
  end
  let(:target) { with_tenant(acme) { VisitorType.find_by!(key: "visitor") } }
  let(:branched) do
    Journey::Legacy.document_for(%w[identity host form policy tasks photo summary], [ { "skip" => "photo", "field" => "hauteur", "equals" => false } ])
  end
  let(:worked) { Journey::Legacy.document_for(%w[identity host policy summary], []) }
  let(:apply_requests) { [] }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      VisitorType.install_defaults!
      JourneyVersion.draft_for(contractor).save_draft!(branched)
      JourneyVersion.draft_for(target).save_draft!(worked) # brouillon travaillé : ni défaut, ni dernière version figée
    end
    driven_by :ipad_webkit_landscape
    watch_console!
    # Toute requête d'application (apply=true) partie du navigateur, relevée par le moteur lui-même.
    with_pw do |pw|
      pw.on("request", lambda { |request|
        next unless request.method == "POST" && request.url.include?("/apply_template")

        body = JSON.parse(request.post_data.to_s) rescue {}
        apply_requests << body if body["apply"] == true
      })
    end
  end

  def draft_row = with_tenant(acme) { JourneyVersion.drafts.find_by!(visitor_type_id: target.id).slice(:document, :sha256) }
  def type_row = with_tenant(acme) { target.reload.attributes.except("updated_at") }

  def open_confirmation!
    sign_in_through_ui("b.keller")
    expect(page).to have_css("[data-testid='signed-in']")
    visit "/app#/admin/visitor_types/#{target.public_id}"
    within("[data-testid='apply-template']") do
      select "Intervenant", from: "Modèle"
      find("button[type=submit]").click # aperçu (libellé tenu par E6-UI)
      expect(page).to have_css("[data-testid='template-changes']",
                               text: "Le parcours en cours d'édition dans le Studio sera remplacé par celui du modèle.")
      find("[data-testid='template-apply']").click
    end
    expect(page).to have_css("[data-testid='journey-replace-confirm']")
    expect(page).to have_css("[data-testid='journey-replace-before']", text: "Identité")
    # Accueil de l'administrateur : la section Kiosques demande si CE navigateur est une tablette (Kiosks.vue) ; un poste
    # de bureau reçoit 401 par conception.
    expected_http_error!(401, "/kiosk/state")
  end

  it "Échap ferme la confirmation : rien n'est appliqué, aucune requête d'application" do
    draft_before = draft_row
    type_before = type_row
    open_confirmation!
    with_pw { |pw| pw.keyboard.press("Escape") } # touche réelle, envoyée par le moteur
    expect(page).to have_no_css("[data-testid='journey-replace-confirm']")
    sleep 0.5 # une application branchée sur la fermeture partirait ici
    expect(apply_requests).to eq([])
    expect(draft_row).to eq(draft_before)
    expect(draft_row[:document]).to eq(worked)
    expect(type_row).to eq(type_before)
    expect(page).to have_no_content("Modifications enregistrées.")
    expect(relevant_errors).to eq([])
  end

  it "« Remplacer » applique le modèle et son parcours (confirm_journey_replace)" do
    open_confirmation!
    find("[data-testid='journey-replace-ok']").click
    expect(page).to have_no_css("[data-testid='journey-replace-confirm']")
    expect(page).to have_content("Modifications enregistrées.")
    expect(apply_requests).to eq([ { "template" => contractor.public_id, "apply" => true, "confirm_journey_replace" => true } ])
    expect(draft_row[:document]).to eq(branched)
    expect(relevant_errors).to eq([])
  end
end
