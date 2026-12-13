# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-10, SECU-06, V2-1 ; règle des écrivains (CONSIGNES, nuit du 02/12) : une écriture et sa ligne
# du journal d'audit vont ensemble, dans UNE transaction ; si le journal échoue, rien n'est écrit. Employés déclarés :
# déclaration, modification, retrait (doux) et import.
RSpec.describe "Employés déclarés : écriture et journal ensemble (V2-1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:csv) { Rack::Test::UploadedFile.new(StringIO.new("Prénom;Nom;Service\nAnne;Martin;Logistique\n"), "text/csv", original_filename: "e.csv") }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def journal_down!(action)
    allow(Seuil::Audit).to receive(:record).and_call_original
    allow(Seuil::Audit).to receive(:record).with(action, any_args).and_raise(ActiveRecord::StatementInvalid, "journal en panne")
  end

  it "ne déclare, ne modifie, ne retire et n'importe rien quand le journal échoue" do
    staff = with_tenant(acme) { create(:site_staff, site: site, name: "Paul Durand", department: "Atelier") }
    journal_down!("site_staff.created")
    expect { post "/app/admin/site_staff", params: { site_staff: { site: site.public_id, name: "Léa Roux" } }, as: :json }.to raise_error(ActiveRecord::StatementInvalid)
    journal_down!("site_staff.updated")
    expect { patch "/app/admin/site_staff/#{staff.public_id}", params: { site_staff: { department: "Accueil" } }, as: :json }.to raise_error(ActiveRecord::StatementInvalid)
    journal_down!("site_staff.deleted")
    expect { delete "/app/admin/site_staff/#{staff.public_id}", as: :json }.to raise_error(ActiveRecord::StatementInvalid)
    journal_down!("site_staff.imported")
    expect { post "/app/admin/site_staff/import", params: { site: site.public_id, file: csv, apply: "1" } }.to raise_error(ActiveRecord::StatementInvalid)
    expect(with_tenant(acme) { SiteStaff.all.map { |s| [ s.name, s.department, s.deactivated_at ] } }).to eq([ [ "Paul Durand", "Atelier", nil ] ])
  end
end
