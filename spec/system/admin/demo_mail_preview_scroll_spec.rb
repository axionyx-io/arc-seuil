# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03, §7.5 (accessibilité WCAG 2.1 AA, clavier, iPad), (contrôle d'Axionyx
# du 28/11 19h50 sur aa77c5c1). Dans « Voir l'e-mail », la fin de l'invitation (« Annuler ma venue ») n'est atteinte qu'en
# faisant défiler le CADRE de l'aperçu. Les liens du visiteur y sont des boutons désactivés, donc jamais focalisables : le
# cadre lui-même doit l'être quand il déborde (tabindex=0, région nommée), pour défiler au clavier ; et il doit défiler au
# doigt sur iPad (geste tactile réel, cadence humaine).
RSpec.describe "Voir l'e-mail : le cadre de l'aperçu défile au clavier et au doigt", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let!(:hall) { create(:site, name: "Hall commun", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:frame) { "[data-testid='mail-text']" }

  before do
    map_groups!(acme)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
  end

  after { SolidQueue::Job.where(class_name: "NotificationDeliveryJob").delete_all }

  # Invitation de l'entité avec un texte d'accueil long (ADM-13, texte personnalisé), comme celle de la démo : l'aperçu
  # déborde de son cadre et « Annuler ma venue » est en bas.
  def invitation_delivered!
    intro = (1..12).map { |i| "Consigne d'accès n° #{i} : présentez-vous à l'accueil avec une pièce d'identité." }.join("\n\n")
    with_tenant(acme) { create(:email_template, intro: intro) }
    participation = with_tenant(acme) do
      visit = create(:visit, site: hall, scheduled_at: 1.day.from_now)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example"))
    end
    with_tenant(acme) do
      Notifier.email(mailer: "VisitorMailer", action: "invitation", to: "marie@radium.example", locale: "fr", visit: participation.visit,
                     params: { visit_visitor: participation })
    end
    job = SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).sole
    job.update!(finished_at: Time.current)
    ActiveJob::Base.execute(job.arguments)
  end

  def open_preview
    invitation_delivered!
    sign_in_through_ui("b.keller")
    visit "/app#/admin/notifications"
    find("tr", text: "m•••@radium.example").click_button("Voir l'e-mail")
    expect(page).to have_css("#{frame} [data-testid='mail-link']", text: "Annuler ma venue")
  end

  # Débordement du cadre, et « Annuler ma venue » entièrement visible DANS le cadre.
  def frame_state
    page.evaluate_script(<<~JS)
      (() => {
        const frame = document.querySelector("#{frame}");
        const last = [...frame.querySelectorAll("[data-testid='mail-link']")].find((b) => b.textContent.trim() === "Annuler ma venue");
        const f = frame.getBoundingClientRect(), b = last.getBoundingClientRect();
        return { overflows: frame.scrollHeight > frame.clientHeight + 1, scrollTop: frame.scrollTop,
                 lastVisible: b.top >= f.top - 1 && b.bottom <= f.bottom + 1 };
      })()
    JS
  end

  it "au clavier (iPad paysage 1024×768) : le cadre qui déborde est atteint par Tab, nommé, et défile jusqu'au dernier bouton" do
    driven_by :ipad_landscape
    open_preview
    expect(frame_state).to include("overflows" => true, "lastVisible" => false)
    region = find(frame)
    expect([ region[:tabindex], region[:role], region[:"aria-label"] ]).to eq([ "0", "region", "Contenu de l'e-mail" ])
    reached = 8.times.any? do
      page.send_keys(:tab)
      page.evaluate_script("document.activeElement.dataset.testid") == "mail-text"
    end
    expect(reached).to be(true)
    # Contrôle d'Axionyx 19h57 : le contour de focus reste DANS le cadre, il ne chevauche pas « Pièces jointes » dessous.
    overlap = page.evaluate_script(<<~JS)
      (() => {
        const f = document.querySelector("#{frame}"), style = getComputedStyle(f);
        const reach = parseFloat(style.outlineOffset) + parseFloat(style.outlineWidth);
        const next = f.nextElementSibling.getBoundingClientRect();
        return { outsideBy: Math.max(0, reach), gap: next.top - f.getBoundingClientRect().bottom };
      })()
    JS
    expect(overlap["outsideBy"]).to be <= overlap["gap"]
    page.send_keys(:end)
    expect { frame_state["lastVisible"] }.to become_true
    expect(frame_state["scrollTop"]).to be > 0
    expect_accessible("envois, aperçu de l'e-mail, cadre défilant au clavier")
  end

  it "au doigt (iPad portrait 820×1180) : un balayage vers le haut à cadence humaine fait apparaître le dernier bouton" do
    driven_by :ipad_portrait
    open_preview
    expect(frame_state).to include("overflows" => true, "lastVisible" => false)
    page.driver.with_playwright_page do |pw|
      box = pw.locator(frame).bounding_box
      x = box["x"] + (box["width"] / 2)
      y = box["y"] + box["height"] - 40
      cdp = pw.context.new_cdp_session(pw)
      touch = ->(type, points) { cdp.send_message("Input.dispatchTouchEvent", params: { type: type, touchPoints: points }) }
      2.times do
        touch.call("touchStart", [ { x: x, y: y } ])
        40.times do |i|
          touch.call("touchMove", [ { x: x, y: y - (12 * (i + 1)) } ]) # 480 px en ≈ 0,65 s, une image sur 60
          sleep 0.016
        end
        sleep 0.15 # arrêt avant de lever : pas de « fling »
        touch.call("touchEnd", [])
        sleep 0.2
      end
      cdp.detach
    end
    expect { frame_state["lastVisible"] }.to become_true
    expect(frame_state["scrollTop"]).to be > 0
  end
end

RSpec::Matchers.define :become_true do
  supports_block_expectations
  match do |block|
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 3
    loop do
      break true if block.call
      break false if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.1
    end
  end
end
