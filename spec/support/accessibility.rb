# frozen_string_literal: true

# Contrôle WCAG 2.1 AA automatisé (CDC §7.5, plan du lot 3 B15) : axe-core (dépendance npm de développement, version
# exacte dans package.json) est évalué dans la page par Playwright. L'évaluation passe par le protocole du navigateur,
# pas par une balise <script> : la CSP imposée de l'application n'est ni contournée ni assouplie pour le test.
module AccessibilityHelpers
  AXE_SOURCE = Rails.root.join("node_modules/axe-core/axe.min.js")
  AXE_TAGS = %w[wcag2a wcag2aa wcag21a wcag21aa].freeze
  BLOCKING_IMPACTS = %w[serious critical].freeze

  # Violations axe de la page courante : [{ id:, impact:, help:, nodes: [sélecteurs] }], toutes gravités confondues.
  def axe_violations(context = "document")
    raise "axe-core absent : npm ci" unless AXE_SOURCE.exist?

    page.driver.with_playwright_page do |pw|
      pw.evaluate(AXE_SOURCE.read) unless pw.evaluate("typeof window.axe === 'object'")
      pw.evaluate(<<~JS)
        axe.run(#{context == 'document' ? 'document' : context.to_json}, { runOnly: { type: "tag", values: #{AXE_TAGS.to_json} } })
          .then((r) => r.violations.map((v) => ({ id: v.id, impact: v.impact, help: v.help,
                                                  nodes: v.nodes.map((n) => n.target.join(" ")) })))
      JS
    end.map(&:symbolize_keys)
  end

  # Échoue sur toute violation sérieuse ou critique (critère du plan B15), avec la liste lisible des écarts.
  # SEUIL_AXE_REPORT=chemin : chaque contrôle y ajoute une ligne (vue, nombre et détail de toutes les violations, même
  # mineures), pour prouver que le contrôle a tourné et suivre les écarts non bloquants.
  def expect_accessible(label, context = "document")
    violations = axe_violations(context)
    if (log = ENV["SEUIL_AXE_REPORT"].presence)
      File.open(log, "a") { |f| f.puts([ label, violations.size, violations.map { |v| "#{v[:id]}(#{v[:impact]})" }.join(" ") ].join("\t")) }
    end
    blocking = violations.select { |v| BLOCKING_IMPACTS.include?(v[:impact]) }
    report = blocking.map { |v| "#{label} : #{v[:id]} (#{v[:impact]}) #{v[:help]} → #{v[:nodes].first(5).join(' | ')}" }
    expect(report).to eq([]), report.join("\n")
  end
end

RSpec.configure { |config| config.include AccessibilityHelpers, type: :system }
