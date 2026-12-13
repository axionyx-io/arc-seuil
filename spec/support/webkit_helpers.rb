# frozen_string_literal: true

# Outils de la passe Safari (spec/system/webkit, exemples `:webkit`) : erreurs de console relevées, gestes au doigt,
# contrôles d'écran (débordement horizontal, cibles ≥ 44 px, contrôles principaux visibles sans défiler) et captures
# tmp/recette/captures/webkit-*.png, à regarder à l'œil.
module WebkitHelpers
  def with_pw(&) = page.driver.with_playwright_page(&)

  # Erreurs de la console et exceptions de la page, depuis l'ouverture de l'onglet (à appeler avant le premier visit).
  def watch_console!
    @console_errors = []
    with_pw do |pw|
      # Les ressources en échec se relèvent par la réponse HTTP (WebKit ne les écrit pas toujours dans la console,
      # Chromium oui) : même relevé dans les deux moteurs.
      pw.on("console", lambda { |msg|
        # « Failed to load resource » : relevé par la réponse HTTP ; « Refused to apply a stylesheet » (WebKit, même texte pour
        # une balise <style> et un attribut style) : relevé, avec sa directive et l'élément, par securitypolicyviolation.
        next unless msg.type == "error" && !msg.text.start_with?("Failed to load resource", "Refused to apply a stylesheet")

        @console_errors << "console: #{msg.text} (#{msg.location['url']}:#{msg.location['lineNumber']})"
      })
      pw.on("response", ->(response) { @console_errors << "HTTP #{response.status} #{response.url}" if response.status >= 400 })
      pw.on("pageerror", ->(error) { @console_errors << "pageerror: #{error.message}" })
      # Détail des refus de la CSP (directive, source, extrait), relevé dans la page dès son ouverture.
      pw.add_init_script(script: <<~JS)
        document.addEventListener("securitypolicyviolation", (e) => {
          const el = e.target && e.target.outerHTML ? e.target.outerHTML.slice(0, 140) : "";
          console.error(`CSP ${e.effectiveDirective} bloqué : ${e.blockedURI || "inline"} source ${e.sourceFile}:${e.lineNumber}:${e.columnNumber} « ${(e.sample || "").slice(0, 80)} » ${el}`);
        }, true);
      JS
    end
  end

  def console_errors = @console_errors.to_a

  # Erreurs attendues par le geste en cours (réseau coupé exprès) : relevé remis à zéro, le contrôle suivant repart de là.
  def clear_console_errors! = @console_errors&.clear

  # Réponse en erreur attendue par conception (ex. 401 de /kiosk tant que la tablette n'est pas activée) : retirée du
  # relevé, nommément.
  def expected_http_error!(status, path)
    @console_errors.reject! { |line| line.match?(%r{\AHTTP #{status} https?://[^/]+#{Regexp.escape(path)}(\?|\z)}) }
  end

  def color_scheme!(value) = with_pw { |pw| pw.emulate_media(colorScheme: value) }

  # Toucher réel (Playwright : touchstart/touchend puis clic, comme un doigt sur Safari iPad).
  def finger_tap(text, role: "button")
    expect(page).to have_selector(:link_or_button, text, disabled: false) if role == "button"
    with_pw { |pw| pw.get_by_role(role, name: text).first.tap_point }
  end

  def finger_tap_css(selector) = with_pw { |pw| pw.locator(selector).first.tap_point }

  # Signature au doigt. WebKit de Playwright n'a pas de geste « glisser » tactile (CDP est propre à Chromium) : le tracé
  # est envoyé comme Safari iPad le produit, en événements de pointeur `pointerType: "touch"` (et TouchEvent quand le
  # moteur sait les construire), à la cadence d'un doigt (une image sur 60), arrêt avant de lever.
  def finger_signature(selector = "[data-testid=signature-pad]")
    with_pw do |pw|
      pw.evaluate(<<~JS, arg: selector)
        async (selector) => {
          const el = document.querySelector(selector);
          const box = el.getBoundingClientRect();
          const x0 = box.left + 30, y0 = box.top + box.height / 2;
          const frame = () => new Promise((r) => setTimeout(r, 16));
          const touchOk = typeof Touch === "function" && typeof TouchEvent === "function";
          const send = (type, x, y, target) => {
            const pointerType = { pointerdown: 1, pointermove: 1, pointerup: 0 };
            target.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, composed: true, pointerId: 7,
              pointerType: "touch", isPrimary: true, clientX: x, clientY: y, buttons: pointerType[type], button: 0,
              pressure: type === "pointerup" ? 0 : 0.5, width: 20, height: 20 }));
          };
          const touch = (type, x, y) => {
            if (!touchOk) return;
            try {
              const t = new Touch({ identifier: 7, target: el, clientX: x, clientY: y, radiusX: 10, radiusY: 10, force: 0.5 });
              const list = type === "touchend" ? [] : [t];
              el.dispatchEvent(new TouchEvent(type, { bubbles: true, cancelable: true, touches: list, targetTouches: list, changedTouches: [t] }));
            } catch (e) { /* moteur sans constructeur Touch : les pointeurs suffisent à signature_pad */ }
          };
          send("pointerdown", x0, y0, el); touch("touchstart", x0, y0);
          let x = x0, y = y0;
          for (let i = 0; i < 30; i++) {
            x = x0 + 8 * (i + 1); y = y0 + (i % 2 === 0 ? -20 : 20);
            send("pointermove", x, y, el); touch("touchmove", x, y);
            await frame();
          }
          await new Promise((r) => setTimeout(r, 150));
          send("pointerup", x, y, el); touch("touchend", x, y);
        }
      JS
    end
  end

  # Contrôles de l'écran courant : aucun débordement horizontal, cibles ≥ 44 × 44 px (une case cochée se mesure à son
  # libellé), éléments `visible` entièrement dans la fenêtre SANS défiler. Retourne la liste des écarts.
  # kiosk: true ajoute les règles propres à la borne (ipad_journey_spec.rb) : police ≥ 18 px, touch-action: manipulation.
  def screen_issues(scope: "body", visible: [], kiosk: false)
    with_pw do |pw|
      pw.evaluate(<<~JS, arg: { scope: scope, visible: visible, kiosk: kiosk })
        ({ scope, visible, kiosk }) => {
          const issues = [];
          const root = document.documentElement;
          if (root.scrollWidth > window.innerWidth + 1) issues.push(`débordement horizontal ${root.scrollWidth} > ${window.innerWidth}`);
          const wide = [...document.querySelectorAll("body *")].filter((el) => {
            const b = el.getBoundingClientRect();
            return b.width && b.right > window.innerWidth + 1 && getComputedStyle(el).position !== "fixed" && !el.closest("[data-scroll-x], .table-scroll, [class*=scroll]");
          }).slice(0, 3).map((el) => `${el.tagName.toLowerCase()}.${[...el.classList].join(".")} → ${Math.round(el.getBoundingClientRect().right)}`);
          if (wide.length && root.scrollWidth > window.innerWidth + 1) issues.push(`dépassent : ${wide.join(", ")}`);
          document.querySelectorAll(`${scope} :is(button, input:not([type=hidden]), select, a[href], [role=button])`).forEach((el) => {
            const style = getComputedStyle(el);
            const r0 = el.getBoundingClientRect();
            if (!r0.width || style.visibility === "hidden" || r0.right <= 0) return; // lien d'évitement hors écran tant qu'il n'a pas le focus
            if (el.closest("[inert], [aria-hidden=true]")) return;
            // Case cochée : son étiquette ; champ fichier (FileInput) : le bouton visible qui l'ouvre (le champ natif est
            // masqué à 1 px, accessible au clavier), comme spec/system/back_office_detail_sizes_spec.rb (fusion du lot C).
            const target = el.matches("input[type=checkbox], input[type=radio]") && el.closest("label") ? el.closest("label")
              : el.matches(".file-input__native") ? (el.parentElement.querySelector(".file-input__button") || el) : el;
            const box = target.getBoundingClientRect();
            const label = (target.textContent || el.getAttribute("aria-label") || el.id || el.tagName).trim().replace(/\\s+/g, " ").slice(0, 40);
            if (box.width < 44 || box.height < 44) issues.push(`cible « ${label} » ${Math.round(box.width)}×${Math.round(box.height)}`);
            if (kiosk) {
              const size = parseFloat(getComputedStyle(target).fontSize);
              if (size < 18) issues.push(`police « ${label} » ${size}px`);
              if (style.touchAction !== "manipulation") issues.push(`touch-action « ${label} » ${style.touchAction}`);
            }
          });
          window.scrollTo(0, 0);
          for (const selector of visible) {
            const all = [...document.querySelectorAll(selector)].filter((el) => el.getBoundingClientRect().width);
            if (!all.length) issues.push(`absent : ${selector}`);
            all.forEach((el) => {
              const b = el.getBoundingClientRect();
              if (b.top < 0 || b.left < 0 || b.bottom > window.innerHeight + 0.5 || b.right > window.innerWidth + 0.5)
                issues.push(`hors de la fenêtre sans défiler : ${selector} « ${el.textContent.trim().slice(0, 30)} » ${Math.round(b.top)}→${Math.round(b.bottom)} / ${window.innerHeight}`);
            });
          }
          return issues;
        }
      JS
    end
  end

  # Capture. Dans WebKit, Playwright pose et retire un <style>body {}</style> pour synchroniser les animations avant
  # chaque capture (screenshotter.ts, shouldToggleStyleSheetToSyncAnimations) : la CSP de l'application le refuse, à
  # juste titre. Ce refus, propre à l'outil de capture, est retiré des erreurs relevées ; tout autre refus reste.
  SCREENSHOT_CSP = %r{\Aconsole: CSP style-src-elem bloqué : inline source :\d+(?::\d+)? «  »\s*(?:<style>body \{\}</style>)?\s*\(}
  def webkit_shot(name)
    dir = Rails.root.join("tmp/recette/captures")
    FileUtils.mkdir_p(dir)
    before = console_errors.size
    with_pw { |pw| pw.screenshot(path: dir.join("#{WEBKIT_PASS_ENGINE}-#{name}.png").to_s, scale: "css", caret: "initial") }
    sleep 0.2
    return unless @console_errors

    tail = @console_errors.drop(before).reject { |line| line.match?(SCREENSHOT_CSP) }
    @console_errors = @console_errors.first(before) + tail
  end

  # WebKit signale une violation `style-src-attr` pour tout <select> (arbre interne du moteur, reproduit sur une page nue,
  # aucun attribut style de l'application) :; /csp-reports dédoublonne ces rapports. Seul ce cas exact est
  # toléré (directive, extrait vide, élément <select>) ; tout autre refus de la CSP reste une erreur.
  WEBKIT_SELECT_CSP = /\Aconsole: CSP style-src-attr bloqué : inline source \S+ «  » <select[ >]/
  def relevant_errors = console_errors.reject { |line| WEBKIT_PASS_ENGINE == :webkit && line.match?(WEBKIT_SELECT_CSP) }

  def webkit_accessible!(label)
    return expect_accessible(label) unless ENV["SEUIL_WEBKIT_SOFT"] == "1"

    blocking = axe_violations.select { |v| AccessibilityHelpers::BLOCKING_IMPACTS.include?(v[:impact]) }
    File.open(Rails.root.join("tmp/webkit-ecarts.txt"), "a") { |f| blocking.each { |v| f.puts("#{WEBKIT_PASS_ENGINE}\t#{label}\taxe #{v[:id]} #{v[:nodes].first(3).join(' | ')}") } }
  end

  # Contrôle complet d'un écran : écarts (aucun attendu), console (aucune erreur), capture.
  def check_webkit_screen!(name, scope: "body", visible: [], kiosk: false)
    issues = screen_issues(scope: scope, visible: visible, kiosk: kiosk)
    errors = relevant_errors
    webkit_shot(name)
    # Relevé sans arrêt (SEUIL_WEBKIT_SOFT=1, diagnostic seulement) : tous les écarts d'une passe dans tmp/webkit-ecarts.txt.
    if ENV["SEUIL_WEBKIT_SOFT"] == "1"
      File.open(Rails.root.join("tmp/webkit-ecarts.txt"), "a") { |f| (issues + errors).each { |line| f.puts("#{WEBKIT_PASS_ENGINE}\t#{name}\t#{line}") } }
      return
    end
    expect(issues).to eq([]), "#{name} : #{issues.join(' ; ')}"
    expect(errors).to eq([]), "#{name} : #{errors.join(' ; ')}"
  end
end

RSpec.configure { |config| config.include WebkitHelpers, :webkit }
