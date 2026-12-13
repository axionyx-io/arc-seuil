# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10 (journal d'audit lisible), CDC §7.5. (ordre d'Axionyx du 28/11,
# lot C) : le Journal affichait tels quels « employee_presence » et « evacuation_report ». Le catalogue lu par
# app/frontend/app/views/AuditLogCatalog.spec.ts (chaque action, type d'objet, champ et valeur nommé en FR/DE/EN) suit
# le code : toute nouvelle action ou valeur écrite par Seuil::Audit.record le rend périmé, et cette spec échoue.
RSpec.describe Seuil::AuditCatalog do
  it "est à jour (bin/rails seuil:audit_catalog)" do
    expect(Rails.root.join(described_class::PATH).read).to eq(described_class.json), "relancer bin/rails seuil:audit_catalog"
  end

  it "couvre tout le catalogue fermé et les valeurs relevées (employee_presence, evacuation_report)" do
    catalog = described_class.build
    expect(catalog["actions"]).to match_array(Seuil::Audit::ACTIONS)
    expect(catalog["subject_types"]).to include("Visit", "Site", "Tenant", "CheckIn", "Notification")
    expect(catalog["values"]["scope"]).to include("evacuation_report")
    expect(catalog["values"]["type"]).to include("evacuation_report")
    expect(catalog["values"]["data_type"]).to include("employee_presence")
  end
end
