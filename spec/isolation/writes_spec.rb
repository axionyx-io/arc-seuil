# frozen_string_literal: true

require "rails_helper"

# Point 3 du plan §6 : écritures croisées refusées, tenant_id figé.
RSpec.describe "Isolation — écritures croisées", :isolation, :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  it "fige tenant_id après création" do
    token = with_tenant(acme) { create(:api_token) }
    with_tenant(acme) do
      expect { token.update!(tenant_id: globex.id) }.to raise_error(ActiveRecord::ReadonlyAttributeError)
    end
  end

  it "refuse d'enregistrer sous Acme un enregistrement rattaché à Globex" do
    with_tenant(acme) do
      token = build(:api_token, tenant: globex)
      expect(token).not_to be_valid
      expect(token.errors[:tenant_id]).to include("n'appartient pas à l'entité courante")
    end
  end

  it "refuse un rôle personnalisé d'une autre entité" do
    role = create(:role, tenant: globex, key: "globex_custom")
    with_tenant(acme) do
      assignment = build(:role_assignment, role: role)
      expect(assignment).not_to be_valid
    end
  end
end
