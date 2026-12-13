# frozen_string_literal: true

require "rails_helper"

# Point 4 du plan §6 : sans entité courante, aucune requête scopée ne passe, et un job ne peut pas
# être mis en file sans entité (il la transporte et la restaure à l'exécution).
RSpec.describe "Isolation — absence d'entité", :isolation do
  let(:acme) { create(:tenant, :acme) }

  it "lève NoTenantSet sur toute requête scopée hors contexte" do
    expect { ApiToken.count }.to raise_error(ActsAsTenant::Errors::NoTenantSet)
    expect { RoleAssignment.first }.to raise_error(ActsAsTenant::Errors::NoTenantSet)
    expect { with_tenant(acme) { ApiToken.count } }.not_to raise_error
  end

  it "refuse de créer un enregistrement scopé sans entité" do
    expect { create(:api_token, tenant: nil) }.to raise_error(ActsAsTenant::Errors::NoTenantSet)
  end

  describe "jobs" do
    let(:job_class) do
      Class.new(ApplicationJob) do
        def self.name = "ProbeJob"

        def perform
          ProbeJobResult.seen << ActsAsTenant.current_tenant&.slug
        end
      end
    end

    before do
      stub_const("ProbeJobResult", Struct.new(:seen).new([]))
      stub_const("ProbeJob", job_class)
    end

    it "refuse la mise en file sans entité et restaure l'entité à l'exécution" do
      expect { job_class.perform_later }.to raise_error(ApplicationJob::TenantRequired)
      with_tenant(acme) { job_class.perform_later }
      stored = SolidQueue::Job.last.arguments # ce qui est réellement persisté dans la file
      expect(stored["current_tenant"]).to eq(acme.to_global_id.to_s)
      ActiveJob::Base.execute(stored)
      expect(ProbeJobResult.seen).to eq([ "acme" ])
      expect(ActsAsTenant.current_tenant).to be_nil
    end

    it "autorise la mise en file sans entité seulement pour un job déclaré tenant_optional!" do
      maintenance = Class.new(ApplicationJob) do
        tenant_optional!
        def self.name = "MaintenanceProbeJob"
        def perform; end
      end
      expect { maintenance.perform_later }.not_to raise_error
    end
  end
end
