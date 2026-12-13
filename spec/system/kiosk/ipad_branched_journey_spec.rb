# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-14, KIO-05, V2-14 (E5) : un parcours AIGUILLÉ publié est joué à la tablette (iPad émulé,
# gestes au doigt) : deux réponses, deux chemins. « Accompagné·e » coché : pas de règlement, récapitulatif aussitôt ;
# non coché : règlement signé au doigt, puis récapitulatif. Le type, lui, garde le règlement dans son parcours en liste :
# seul le parcours servi (journey, même source que le serveur) fait sauter l'écran ; le serveur juge sur le même chemin.
RSpec.describe "Kiosque : parcours aiguillé joué sur iPad (V2-14, E5)", :aggregate_failures, :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:flow) { %w[identity host form policy summary] }
  let(:visitor_type) do
    with_tenant(acme) do
      create(:policy, kind: "internal", version: 1, active: true, validity_days: 365, body_i18n: { "fr" => "Texte du règlement.", "de" => "Text", "en" => "Text" })
      VisitorType.install_defaults!
      VisitorType.find_by!(key: "visitor").tap do |type|
        create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean", label_i18n: { "fr" => "Je suis accompagné·e", "de" => "Begleitet", "en" => "Accompanied" })
      end
    end
  end
  let(:captures) { Rails.root.join("tmp/recette/captures") }

  before do
    driven_by :ipad_landscape
    map_groups!(acme)
    document = Journey::Legacy.document_for(flow, [ { "skip" => "policy", "field" => "accompagne", "equals" => true } ])
    # Version publiée de la tablette (socle KioskPublication, ADR-0031) : brouillon enregistré puis publié (Journey::Part).
    with_tenant(acme) { JourneyVersion.draft_for(visitor_type).save_draft!(document) }
    KioskPublication.publish!(hall.site_tenant_for(acme), author: nil)
  end

  def with_page(&) = page.driver.with_playwright_page(&)

  def tap_button(text)
    expect(page).to have_button(text, disabled: false)
    with_page { |pw| pw.get_by_role("button", name: text).first.tap_point }
  end

  def sign_with_finger
    with_page do |pw|
      box = pw.locator("[data-testid=signature-pad]").bounding_box
      x = box["x"] + 30
      y = box["y"] + (box["height"] / 2)
      cdp = pw.context.new_cdp_session(pw)
      touch = ->(type, points) { cdp.send_message("Input.dispatchTouchEvent", params: { type: type, touchPoints: points }) }
      touch.call("touchStart", [ { x: x, y: y } ])
      30.times do |i|
        touch.call("touchMove", [ { x: x + (8 * (i + 1)), y: y + (i.even? ? -20 : 20) } ])
        sleep 0.016
      end
      sleep 0.15
      touch.call("touchEnd", [])
      cdp.detach
    end
  end

  def read_and_sign
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='policy']")
    expect(page).to have_css("[data-testid='policy-text']")
    page.execute_script("const el = document.querySelector('[data-testid=policy-text]'); el.scrollTop = el.scrollHeight;")
    expect(page).to have_no_css(".kiosk-hint")
    sign_with_finger
  end

  def capture(name)
    FileUtils.mkdir_p(captures)
    with_page { |pw| pw.screenshot(path: captures.join("ipad-aiguille-#{name}.png").to_s, scale: "css", animations: "disabled") }
  end

  def arrive(first, last, accompanied:)
    expect(page).to have_css("[data-testid='action-choice']")
    tap_button("Je n'ai pas de rendez-vous")
    tap_button("Visiteur")
    fill_in "Prénom", with: first
    fill_in "Nom", with: last
    tap_button("Continuer")
    fill_in(find("#host-query")[:id], with: "Fav")
    tap_button("David Favre")
    expect(page).to have_css("[data-testid='kiosk-screen'][data-screen='form']")
    with_page { |pw| pw.get_by_text("Je suis accompagné·e").tap_point } if accompanied
    capture("#{accompanied ? 'oui' : 'non'}-formulaire")
    tap_button("Continuer")
  end

  it "deux réponses, deux chemins : sans règlement si accompagné·e, règlement signé au doigt sinon" do
    activate_kiosk(create(:kiosk, site: hall))
    arrive("Ada", "Accompagnée", accompanied: true)
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    expect(page).to have_no_css("[data-testid='signature-pad']")
    capture("oui-recapitulatif")
    with_tenant(acme) do
      expect(CheckIn.sole).to have_attributes(skipped_screens: [ "policy" ])
      expect(CheckIn.sole.journey_version.visitor_type_id).to eq(visitor_type.id)
      expect(Signature.count).to eq(0)
    end

    tap_button("Terminer")
    arrive("Bea", "Seule", accompanied: false)
    read_and_sign
    capture("non-reglement")
    tap_button("J'ai lu et j'accepte")
    expect(page).to have_css("[data-testid='summary']", text: "David Favre est prévenu·e")
    capture("non-recapitulatif")
    with_tenant(acme) do
      second = CheckIn.order(:id).last
      expect(second.skipped_screens).to be_nil
      expect(Signature.where(check_in: second).count).to eq(1)
    end
  end
end
