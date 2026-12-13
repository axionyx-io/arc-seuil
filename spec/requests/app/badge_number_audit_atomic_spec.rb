# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2-13, ADM-10, règle 4 (toute action sensible journalisée). Geste réel d'Axionyx du
# 02/12 au soir : le journal de « badge.number_set » a échoué (serveur de développement non relancé, action inconnue) et le
# numéro était ENREGISTRÉ quand même — une écriture sans sa ligne de journal. Le numéro et son journal vont dans UNE
# transaction : si le journal ne s'écrit pas, le numéro n'est pas changé (tout ou rien).
RSpec.describe "Numéro de badge : numéro et journal, tout ou rien (V2-13, règle 4)", :midday, :roles do
  let(:acme) { create(:tenant, :acme, badge_mode: "number") }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:check_in) do
    with_tenant(acme) do
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie")
      visit = create(:visit, site: site, status: "arrived", scheduled_at: 1.hour.ago, duration_min: 240)
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: 1.hour.ago, badge_number: "7")
    end
  end

  before { map_groups!(acme) }

  def set_number(number) = patch("/app/check_ins/#{check_in.public_id}/badge_number", params: { badge_number: number }, as: :json)

  it "garde l'ancien numéro et n'écrit rien quand le journal échoue" do
    sign_in("a.martin")
    allow(Seuil::Audit).to receive(:record).and_call_original
    allow(Seuil::Audit).to receive(:record).with("badge.number_set", any_args).and_raise(ActiveRecord::StatementInvalid, "journal indisponible")
    expect { set_number("8") }.to raise_error(ActiveRecord::StatementInvalid)
    expect(with_tenant(acme) { check_in.reload.badge_number }).to eq("7")
    expect(with_tenant(acme) { AuditEvent.where(action: "badge.number_set").count }).to eq(0)
  end

  it "écrit le numéro et son journal ensemble quand tout va bien" do
    sign_in("a.martin")
    set_number("8")
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { [ check_in.reload.badge_number, AuditEvent.where(action: "badge.number_set").sole.after_data ] })
      .to eq([ "8", { "badge_number" => "8", "previous_badge_number" => "7" } ])
  end
end
