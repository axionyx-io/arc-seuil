# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07 (SMS d'évacuation), SECU-06 (journal fidèle). Contrôle d'Axionyx du 28/11 sur la démo
# d47b31f8 (lot C, c2) : le journal écrivait « SMS d'évacuation envoyé » alors qu'AUCUN SMS n'était parti (exercice, aucun
# présent avec accord SMS). Le journal dit ce qui s'est passé : la demande (« evacuation.sms_sent », son sens d'origine,
# libellé « demandé » ; décision d'Axionyx du 28/11 19h41 : l'historique n'est pas réinterprété), puis le résultat réel
# de la remise (nouvelle action « evacuation.sms_delivered » avec le nombre remis, seulement si au moins un est parti ;
# sinon « evacuation.sms_failed ») ; quand personne n'est joignable, « evacuation.sms_none » dit 0 et pourquoi.
RSpec.describe "Journal du SMS d'évacuation fidèle (URG-07)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  def present!(last_name, phone, sms: false)
    with_tenant(acme) do
      visit = create(:visit, site: hall)
      visitor = create(:visitor, last_name: last_name, phone: phone)
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: sms)
      create(:check_in, visit: visit, site: hall, visitor: visitor)
    end
  end

  def start!(drill:)
    post "/app/evacuations", params: { site: hall.public_id, drill: drill }, as: :json
    response.parsed_body.dig("evacuation", "public_id")
  end

  def run_job = SolidQueue::Job.where(class_name: "EvacuationSmsJob", finished_at: nil).each { |j| ActiveJob::Base.execute(j.arguments) && j.update!(finished_at: Time.current) }
  def events(prefix = "evacuation.sms") = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action.start_with?(prefix) }

  before do
    map_groups!(acme)
    sign_in("c.rossi")
  end

  it "exercice sans aucun présent joignable avec accord SMS : aucune ligne « envoyé », une ligne qui dit 0 et pourquoi" do
    present!("Curie", "079 123 45 67") # numéro, mais pas d'accord SMS
    present!("Meitner", "079 765 43 21")
    id = start!(drill: true)
    post "/app/evacuations/#{id}/sms", params: { drill_confirmed: true }, as: :json
    expect(response.parsed_body).to include("queued" => 0, "without_consent" => 2, "reason" => "no_consent")
    run_job
    expect(events.map(&:action)).to eq([ "evacuation.sms_none" ])
    expect(events.sole.after_data).to include("queued" => 0, "reason" => "no_consent", "without_consent" => 2, "drill" => true)
    expect(Seuil::Adapters::Sms::Fake.deliveries).to be_empty
  end

  it "sans aucun présent : 0 SMS, « aucun présent sur le site »" do
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body).to include("queued" => 0, "reason" => "nobody_present")
    expect(events.map(&:action)).to eq([ "evacuation.sms_none" ])
  end

  it "présents sans numéro utilisable : 0 SMS, « aucun numéro utilisable »" do
    present!("SansNumero", nil)
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body).to include("queued" => 0, "reason" => "no_phone")
    expect(events.sole.after_data).to include("reason" => "no_phone", "without_phone" => 1)
  end

  it "passerelle absente : 0 SMS, la raison est journalisée" do
    present!("Curie", "079 123 45 67", sms: true)
    id = start!(drill: false)
    allow(CrossTenant::Emergency).to receive_messages(sms_tenant_ids: [], platform_sms_fallback?: false)
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body["error"]).to eq("unavailable")
    expect(events.sole).to have_attributes(action: "evacuation.sms_none")
    expect(events.sole.after_data).to include("queued" => 0, "reason" => "gateway_unavailable")
  end

  it "deux présents joignables : demande (2 destinataires), puis « 2 envoyés » seulement une fois remis" do
    present!("Curie", "079 123 45 67", sms: true)
    present!("Meitner", "079 765 43 21", sms: true)
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body).to include("queued" => 2)
    expect(events.map(&:action)).to eq([ "evacuation.sms_sent" ]) # la demande seule : rien de remis avant le job
    run_job
    expect(events.map(&:action)).to eq(%w[evacuation.sms_sent evacuation.sms_delivered])
    expect(events.last.after_data).to include("sent" => 2, "failed" => 0)
    expect(events.map(&:after).join).not_to include("Curie", "79123")
  end

  it "tout refusé par la passerelle : « non remis », jamais « envoyé »" do
    present!("Curie", "079 123 45 67", sms: true)
    id = start!(drill: false)
    allow(Seuil::Adapters::Sms::Fake).to receive(:new).and_wrap_original do |original, **kw|
      original.call(**kw).tap { |fake| allow(fake).to receive(:send_sms).and_raise(Seuil::Adapters::Sms::Base::Unavailable) }
    end
    post "/app/evacuations/#{id}/sms", as: :json
    run_job
    expect(events.map(&:action)).to eq(%w[evacuation.sms_sent evacuation.sms_failed])
    expect(events.last.after_data).to include("sent" => 0, "failed" => 1)
  end
end
