# frozen_string_literal: true

# V2-12 (règle de C) : mesure de TOUTES les paires champ (input, select) + bouton posées sur la même rangée ; écart des
# centres ≤ 1 px et hauteurs égales (± 1 px). Partagée par spec/system/field_button_alignment_spec.rb (Chromium, tout le
# back-office) et spec/system/webkit/studio_twin_toolbar_alignment_spec.rb (WebKit, barre de la tablette du Studio : le
# select y mesurait 47 px contre 44, coup d'œil d'Axionyx du 07/12 13h48).
module FieldButtonMeasure
  # Rend { pairs: [...], bad: [...] } ; inject: pose un message d'erreur de deux lignes sous chaque champ apparié avant de
  # mesurer (marqué data-robot-error, retiré ensuite), sauf dans le ruban de l'éditeur riche (aucune erreur n'y paraît).
  MEASURE_JS = <<~JS
    ((inject) => {
      document.querySelectorAll("[data-robot-error]").forEach((e) => e.remove());
      const visible = (el) => {
        const r = el.getBoundingClientRect(); const cs = getComputedStyle(el);
        return r.width > 1 && r.height > 1 && cs.visibility !== "hidden" && cs.display !== "none" && !el.closest("[hidden]");
      };
      const fieldSel = 'input:not([type=checkbox]):not([type=radio]):not([type=hidden]):not([type=file]):not([type=color]):not([type=range]), select';
      const buttonSel = 'button, a.button, input[type=submit], input[type=button]';
      const label = (el) => (el.tagName.toLowerCase() + (el.id ? "#" + el.id : "") + (el.getAttribute("name") ? "[" + el.getAttribute("name") + "]" : "") +
        (el.tagName === "BUTTON" || el.tagName === "A" ? " «" + el.textContent.trim().slice(0, 30) + "»" : ""));
      // Même conteneur : formulaire, barre de filtres ou rangée ; jamais deux cellules de tableau différentes. Un panneau
      // latéral (aside : la tablette simulée du Studio) est son propre conteneur : son bouton n'est jamais la rangée d'un champ
      // de la colonne voisine (E6 07/12 : « Type de visiteur » de l'onglet Parcours apparié à « Essayer la tablette »).
      const scope = (el) => el.closest("form, .filters, .form--inline, [role=search], fieldset, aside, main, [data-testid=kiosk-screen], body");
      const pairsOf = () => {
        const fields = [...document.querySelectorAll(fieldSel)].filter(visible);
        const buttons = [...document.querySelectorAll(buttonSel)].filter(visible).filter((b) => !b.closest("nav, .topbar, .lang, header"));
        const pairs = [];
        for (const f of fields) {
          const fr = f.getBoundingClientRect();
          for (const b of buttons) {
            if (scope(b) !== scope(f) || b.closest("td") !== f.closest("td") || b.contains(f)) continue;
            const br = b.getBoundingClientRect();
            if (Math.min(fr.bottom, br.bottom) - Math.max(fr.top, br.top) <= 0) continue; // pas sur la même rangée
            if (br.left < fr.right && br.right > fr.left) continue; // l'un au-dessus de l'autre, pas côte à côte
            const gap = br.left >= fr.right ? br.left - fr.right : fr.left - br.right;
            if (gap > 480) continue;
            pairs.push([f, b]);
          }
        }
        return pairs;
      };
      let pairs = pairsOf();
      // Paires nommées hors de la règle générale (ses boutons d'en-tête et de navigation sont écartés) : en-tête du Studio,
      // liste « Site » (libellé au-dessus) et onglets Parcours/Apparence/Textes, 9 px plus bas à 1440 (geste final des
      // 18 points, Axionyx 08/12 10h14). Mesurées quand elles sont sur la même rangée (à 390 px, elles passent à la ligne).
      for (const [fs, bs] of [[".studio-head .studio-site select", ".studio-head .studio-tab"]]) {
        const f = [...document.querySelectorAll(fs)].find(visible); const b = [...document.querySelectorAll(bs)].find(visible);
        if (!f || !b) continue;
        const fr = f.getBoundingClientRect(); const br = b.getBoundingClientRect();
        if (Math.min(fr.bottom, br.bottom) - Math.max(fr.top, br.top) > 0) pairs.push([f, b]);
      }
      if (inject) {
        const seen = new Set();
        for (const [f] of pairs) {
          if (seen.has(f)) continue; seen.add(f);
          // Ruban de l'éditeur de texte riche (lot 3) : ses listes (style, police, taille) sont des commandes de barre
          // d'outils, jamais validées ni suivies d'un message d'erreur ; ses paires restent mesurées sans erreur.
          if (f.closest(".rt-ribbon")) continue;
          // En-tête du Studio : la liste « Site » choisit l'écran, sans validation ni message d'erreur ; un message posé
          // dessous l'élargirait et renverrait les onglets à la ligne (mesure faussée). Mesurée sans erreur.
          if (f.closest(".studio-head")) continue;
          const p = document.createElement("p"); p.className = "error"; p.setAttribute("data-robot-error", "");
          p.textContent = "Message d'erreur de mesure, assez long pour tenir sur deux lignes sous le champ qu'il accompagne.";
          const host = f.closest("label, .field");
          if (host && host !== f) host.appendChild(p); else f.insertAdjacentElement("afterend", p);
        }
      }
      const out = []; const bad = [];
      document.querySelectorAll("[data-robot-row]").forEach((e) => e.removeAttribute("data-robot-row"));
      for (const [f, b] of pairs) {
        const row = f.closest("form, .filters, .form--inline, fieldset, td") || f.parentElement;
        if (row) row.setAttribute("data-robot-row", "");
        const fr = f.getBoundingClientRect(); const br = b.getBoundingClientRect();
        const dc = Math.abs((fr.top + fr.bottom) / 2 - (br.top + br.bottom) / 2); const dh = Math.abs(fr.height - br.height);
        const text = label(f) + " + " + label(b) + " : centres " + dc.toFixed(1) + " px, hauteurs " + fr.height.toFixed(1) + "/" + br.height.toFixed(1);
        out.push(text);
        if (dc > 1 || dh > 1) bad.push(text);
      }
      return { pairs: out.length, bad };
    })
  JS
end
