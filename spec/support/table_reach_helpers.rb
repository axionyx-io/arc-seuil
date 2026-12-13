# frozen_string_literal: true

# Tableaux du back-office à boutons d'action (Sur site, Registre, Visites, Colis), données comme
# sur la démonstration (noms et entreprises longs, badges désactivés ou émis, colis), et relevé des boutons qui ne sont
# pas entiers sous les yeux. Partagé par spec/system/reception/table_actions_reachable_spec.rb et la passe Safari.
module TableReachHelpers
  def seed_on_site_tables!(acme, site)
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    map_groups!(acme)
    with_tenant(acme) do
      type = VisitorType.install_defaults!.find { |t| t.key == "visitor" }
      host = create(:user, name: "Léa Fontaine-Rochat")
      [ %w[Damien Barras Cimes\ Ingénierie\ SA], %w[Océane Pittet Delta\ Maintenance\ Sàrl], %w[Maximilien Vuilleumier-Delacrétaz Laboratoires\ Horlogers\ Réunis\ SA] ]
        .each do |first, last, company|
          visit = create(:visit, site: site, visitor_type: type, scheduled_at: Time.current, host_user: host)
          participation = create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: first, last_name: last, company: company))
          check_in = ArrivalRecorder.announced!(participation, site: site, origin: "desk")
          # Comme sur la démonstration : badges désactivés ou émis par le contrôle d'accès simulé (libellés longs).
          create(:badge, check_in: check_in, sync_state: first == "Océane" ? "issued" : "deactivated")
        end
      visit = create(:visit, site: site, visitor_type: type, scheduled_at: 2.hours.from_now, host_user: host)
      create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Jean", last_name: "Attendu", company: "Globex Services SA"))
      2.times { create(:parcel, site: site, recipient_user: host, carrier: "Transports Internationaux Express SA") }
    end
  end

  # Boutons d'action d'un tableau qui ne sont pas ENTIERS SOUS LES YEUX, sans rien faire défiler : chaque bouton est
  # dans la fenêtre et dans chaque ancêtre qui rogne (tout overflow-x autre que visible, région défilante comprise). Une
  # action cachée derrière une région qu'on ne sait pas devoir faire défiler (barre de défilement masquée sur iPad et
  # macOS) ne compte pas comme atteignable.
  def unreachable_actions(selector)
    page.evaluate_script(<<~JS)
      (() => { const out = [];
        document.querySelectorAll(#{selector.to_json}).forEach((el) => {
          const b = el.getBoundingClientRect();
          if (!b.width) return;
          let ok = b.left >= -0.5 && b.right <= window.innerWidth + 0.5;
          for (let a = el.parentElement; ok && a && a !== document.documentElement; a = a.parentElement) {
            if (getComputedStyle(a).overflowX === 'visible') continue;
            const r = a.getBoundingClientRect();
            if (b.left < r.left - 0.5 || b.right > r.right + 0.5) ok = false;
          }
          if (!ok) out.push(`« ${el.textContent.trim()} » ${Math.round(b.left)}→${Math.round(b.right)} / ${window.innerWidth}`);
        });
        return out; })()
    JS
  end
end

RSpec.configure { |config| config.include TableReachHelpers, type: :system }
