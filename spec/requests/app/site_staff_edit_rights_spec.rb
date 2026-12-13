# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-1 (employés déclarés), URG-01 ; décision d'Axionyx du 03/12, 02h46 : modifier un employé
# déclaré demande le MÊME droit que le déclarer (settings.manage, administrateur de l'entité). Réception, sécurité et hôte :
# PATCH refusé (403), rien n'est modifié, rien n'est journalisé ; l'administrateur : modifié et journalisé.
RSpec.describe "Employés déclarés : droit de modifier (V2-1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let!(:staff) { with_tenant(acme) { create(:site_staff, site: site, name: "Paul Durand", department: "Logistique") } }

  before { map_groups!(acme) }

  def audit_count = with_tenant(acme) { AuditEvent.where(action: "site_staff.updated").count }

  %w[a.martin c.rossi d.favre].each do |login|
    it "#{login} (sans settings.manage) : PATCH 403, nom et service inchangés, rien au journal" do
      sign_in(login)
      patch "/app/admin/site_staff/#{staff.public_id}", params: { site_staff: { name: "Paul Dupont", department: "Atelier" } }, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(with_tenant(acme) { staff.reload.slice(:name, :department) }).to eq("name" => "Paul Durand", "department" => "Logistique")
      expect(audit_count).to eq(0)
    end
  end

  it "b.keller (administrateur) : modifié et journalisé (site_staff.updated, champs sans valeur)" do
    sign_in("b.keller")
    patch "/app/admin/site_staff/#{staff.public_id}", params: { site_staff: { name: "Paul Dupont", department: "Atelier" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { staff.reload.slice(:name, :department) }).to eq("name" => "Paul Dupont", "department" => "Atelier")
    event = with_tenant(acme) { AuditEvent.where(action: "site_staff.updated").sole }
    expect(event.after_data).to include("fields" => match_array(%w[name department]))
    expect(event.after).not_to include("Paul")
  end
end
