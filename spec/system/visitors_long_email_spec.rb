# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/demo")

# Exigences couvertes : VIS-10 (carnet d'adresses), V2-4, §7.5 (tableaux tenus dans leur carte, cibles visibles) ; décision
# d'Axionyx du 03/12 (geste du carnet sur 19c9c7af : en allemand à 1024 px, des adresses de 32 à 34 caractères faisaient
# déborder le tableau de 73 px et « Wiederverwenden » demandait de faire glisser la page). Robot : des adresses de
# 40 caractères, en DE, à 1024 et 768 px : le tableau reste dans sa carte, la page ne défile pas en largeur, le bouton
# « Wiederverwenden » est entièrement visible et rien ne le couvre ; l'adresse reste entière (coupée proprement, jamais
# tronquée).
RSpec.describe "Carnet : adresses e-mail longues (VIS-10, §7.5)", type: :system do
  def self.emails = [
    "anne-catherine.vonderweid@lab-acme.example",
    "jean-baptiste.de-montmollin@rd.globex.example",
    "marie-therese.schaerer-ruch@site-acme.example"
  ].map { |base| base.sub(/\A[^@]+/) { |local| local.ljust(40 - (base.length - local.length), "x")[0, 40 - (base.length - local.length)] } }

  # Adresses hostiles du re-geste sur eee41909 : des morceaux de 24 caractères exactement
  # (« hohenzollernsigmaringen@ », « verwaltungsgesellschaft. ») faisaient déborder le tableau quand un seuil de longueur
  # décidait de la coupure ; plus un morceau de 30 caractères. Une longueur ne garantit jamais une largeur.
  def self.hostile = [
    "konstantin.alexander.hohenzollernsigmaringen@verwaltungsgesellschaft.example",
    "abcdefghijklmnopqrstuvwxyzabcd@globex.example"
  ]

  before do
    Seuil::Seeds::Demo.new.run
    ActsAsTenant.with_tenant(Tenant.find_by!(slug: "acme")) do
      self.class.hostile.each_with_index do |email, i|
        Visitor.create!(first_name: "Anna#{i}", last_name: "Abend", company: "Acme Verwaltung", email: email)
      end
      self.class.emails.each_with_index do |email, i|
        Visitor.create!(first_name: "Zoé#{i}", last_name: "Longuemare", company: "Globex Forschung AG", email: email)
      end
    end
  end

  def layout_problems
    page.evaluate_script(<<~JS)
      (() => {
        const problems = [];
        const table = document.querySelector("main table[data-testid='visitors']");
        const panel = table.closest(".panel");
        if (table.getBoundingClientRect().right > panel.getBoundingClientRect().right + 1) problems.push("table hors de la carte");
        if (document.documentElement.scrollWidth > window.innerWidth + 1) problems.push("défilement horizontal de la page");
        table.querySelectorAll("tbody [data-action='reuse']").forEach((button) => {
          // Chaque bouton amené au milieu de l'écran (défilement VERTICAL seulement, comme au doigt) : sous la ligne de
          // flottaison, la barre d'onglets fixe du bas le recouvre normalement.
          button.scrollIntoView({ block: "center", inline: "nearest", behavior: "instant" });
          const r = button.getBoundingClientRect();
          if (r.left < 0 || r.right > window.innerWidth || r.right > panel.getBoundingClientRect().right + 1) problems.push("bouton hors de vue");
          const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
          if (hit && !button.contains(hit)) problems.push("bouton couvert par " + hit.tagName.toLowerCase() + "." + String(hit.className).split(" ").join(".") + " à y=" + Math.round(r.top + r.height / 2) + "/" + window.innerHeight);
        });
        return problems;
      })()
    JS
  end

  it "garde le tableau dans sa carte et « Wiederverwenden » visible, en allemand à 1024 et 768 px, adresses hostiles comprises" do
    expect(self.class.emails.map(&:length).uniq).to eq([ 40 ])
    sign_in_through_ui("b.keller")
    visit "/app"
    find("[data-testid='language-select']").select("DE")
    expect(page).to have_css("html[lang='de']", wait: 10)
    [ [ 1024, 768 ], [ 768, 1024 ] ].each do |width, height|
      page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: width, height: height) }
      visit "about:blank"
      visit "/app#/visitors"
      (self.class.emails + self.class.hostile).each do |email| # adresse entière
        expect(page).to have_css("table[data-testid='visitors'] td", text: email)
      end
      sleep 0.5
      rows = all("table[data-testid='visitors'] tbody tr").map { |tr| tr.find("[data-action='reuse']").text }
      expect(rows).to all(eq("Wiederverwenden"))
      expect(layout_problems.uniq.map { |problem| "#{width} px : #{problem}" }).to eq([])
    end
  end

  # Points de coupure (condition d'Axionyx du 03/12 à l'exception de table_cells, relecture de a03770d8) : l'adresse se
  # coupe D'ABORD après « @ » et « . » ; une coupure après un trait d'union est acceptée (comportement normal du
  # navigateur, lisible) ; une coupure au milieu d'un morceau n'est qu'un DERNIER RECOURS, quand le morceau ne tient pas
  # dans la colonne. L'adresse de la démo (28 caractères, sans trait d'union) passe à la ligne en allemand à 1024 px :
  # chaque ligne rendue finit par « @ » ou « . », sauf la dernière ; les adresses à traits d'union, par « @ », « . » ou « - ».
  def email_lines(email)
    page.evaluate_script(<<~JS)
      (() => {
        // L'élément de l'ADRESSE dans la cellule (assemblage A+B+C, 07/12 : la cellule porte aussi le téléphone du lot B).
        const td = Array.from(document.querySelectorAll("table[data-testid='visitors'] td.cell-email .visitor-email")).find((c) => c.textContent.replace(/\s+/g, "") === #{email.to_json});
        const lines = new Map();
        const walker = document.createTreeWalker(td, NodeFilter.SHOW_TEXT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          for (let i = 0; i < node.textContent.length; i++) {
            if (!node.textContent[i].trim()) continue;
            const range = document.createRange();
            range.setStart(node, i);
            range.setEnd(node, i + 1);
            const top = Math.round(range.getBoundingClientRect().top);
            lines.set(top, (lines.get(top) || "") + node.textContent[i]);
          }
        }
        return Array.from(lines.entries()).sort((a, b) => a[0] - b[0]).map((entry) => entry[1]);
      })()
    JS
  end

  it "coupe l'adresse de la démo (28 caractères) en allemand à 1024 px seulement après « @ » ou « . »" do
    sign_in_through_ui("b.keller")
    visit "/app"
    find("[data-testid='language-select']").select("DE")
    expect(page).to have_css("html[lang='de']", wait: 10)
    page.driver.with_playwright_page { |pw| pw.set_viewport_size(width: 1024, height: 768) }
    visit "about:blank"
    visit "/app#/visitors"
    expect(page).to have_css("table[data-testid='visitors'] td", text: "lise.meitner@exemple.example")
    sleep 0.5
    lines = email_lines("lise.meitner@exemple.example")
    expect(lines.join).to eq("lise.meitner@exemple.example")
    expect(lines.size).to be > 1 # elle passe bien à la ligne (sinon la preuve ne porte sur rien)
    expect(lines[0...-1]).to all(match(/[@.]\z/))
    self.class.emails.each do |email| # adresses à traits d'union : coupure après « @ », « . » ou « - », jamais ailleurs
      expect(email_lines(email)[0...-1]).to all(match(/[@.-]\z/)), email
    end
  end
end
