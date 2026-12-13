# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-06 (audit neutre du 26/11, écrans techniques : le journal affichait des clés
# techniques, « role.granted », et du JSON). Chaque action du catalogue fermé (Seuil::Audit::ACTIONS) a un libellé
# lisible dans chaque langue de l'interface ; l'écran l'affiche, la clé reste en infobulle pour l'expert. Refonte visuelle
# 27/11, point 21 (constat de la passe visuelle sur la démo) : le filtre « Action » listait les familles en clés brutes
# (« api_token.* », « backup.* ») ; chaque famille a maintenant son libellé.
RSpec.describe Seuil::Audit do
  it "a un libellé lisible pour chaque action du catalogue, en FR, DE et EN" do
    %w[fr de en].each do |locale|
      labels = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "audit", "labels") || {}
      missing = described_class::ACTIONS.reject { |action| labels[action.tr(".", "_")].present? }
      expect(missing).to be_empty, "#{locale} : #{missing.first(5).join(', ')}…"
    end
  end

  it "a un libellé lisible pour chaque famille d'actions du filtre, en FR, DE et EN" do
    families = described_class::ACTIONS.map { |action| action.split(".").first }.uniq
    %w[fr de en].each do |locale|
      labels = JSON.parse(Rails.root.join("app/frontend/locales/#{locale}.json").read).dig("app", "audit", "family_labels") || {}
      missing = families.reject { |family| labels[family].present? }
      expect(missing).to be_empty, "#{locale} : #{missing.first(5).join(', ')}…"
    end
    expect(Rails.root.join("app/frontend/app/views/AuditLog.vue").read).not_to include("{{ f }}*")
  end

  it "affiche le libellé dans le journal, jamais la clé seule" do
    view = Rails.root.join("app/frontend/app/views/AuditLog.vue").read
    expect(view).to include("app.audit.labels.")
    expect(view).not_to include("<code>{{ event.action }}</code>")
  end
end
