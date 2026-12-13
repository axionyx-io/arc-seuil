# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : NOT-07, VIS-10, SECU-06, ADM-10, RGPD-04, V2-9, décisions d'Axionyx du 02/12 23h44 et
# suivantes (contrôle du code du lot B ; défaut du geste « numéro écrit sans journal ») :
# - changer le numéro d'une fiche RETIRE l'accord durable (nouvel accord requis), journalisé ; aucun SMS de rappel ni à
#   l'ancien ni au nouveau numéro ;
# - enregistrer sans changer le numéro ne change rien (ni journal, ni accord) ; vider le numéro est un geste explicite
#   (« erase ») ;
# - numéro + retrait + journal en UNE transaction : journal en échec → rien ne change, 422 lisible ;
# - export RGPD avec la date de retrait ; carnet sans numéro en clair ; ancien numéro non E.164 masqué quand même.
RSpec.describe "Fiche contact : changement de numéro (décision 23h44)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  let(:hall) { create(:site, name: "Hall", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:marie) do
    with_tenant(acme) { create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example", phone: "+41790000000", sms_consent_at: 1.day.ago) }
  end

  before do
    map_groups!(acme)
    sign_in("a.martin")
  end

  def patch_phone(**visitor) = patch("/app/visitors/#{marie.public_id}", params: { visitor: visitor }, as: :json)
  def journal = with_tenant(acme) { AuditEvent.where(action: %w[visitor_book.phone_changed visit.sms_consent]).order(:id).map { |e| [ e.action, e.after_data ] } }

  it "changer le numéro retire l'accord durable, journalisé ; aucun rappel par SMS ensuite" do
    later = with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: 3.days.from_now.change(hour: 10)), visitor: marie) }
    patch_phone(phone: "079 765 43 21")
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { marie.reload.then { |m| [ m.phone, m.sms_consent_at, m.sms_consent_withdrawn_at.present? ] } }).to eq([ "+41797654321", nil, true ])
    expect(journal).to eq([ [ "visitor_book.phone_changed", { "from" => "+41 •• ••• •• 00", "to" => "+41 •• ••• •• 21" } ],
                            [ "visit.sms_consent", { "consent" => false, "via" => "phone_change" } ] ])
    eve = (later.visit.scheduled_at.in_time_zone(zone).to_date - 1).in_time_zone(zone).change(hour: 18)
    with_tenant(acme) { VisitReminder.run!(now: eve) }
    expect(with_tenant(acme) { Notification.where(template: "sms.visit_reminder").count }).to eq(0)
  end

  it "enregistrer le même numéro, ou un champ vide sans « effacer » : rien ne change" do
    patch_phone(phone: "079 000 00 00")
    patch_phone(phone: "")
    expect(with_tenant(acme) { marie.reload.then { |m| [ m.phone, m.sms_consent_at.present? ] } }).to eq([ "+41790000000", true ])
    expect(journal).to eq([])
    patch_phone(phone: "", erase: true)
    expect(with_tenant(acme) { marie.reload.then { |m| [ m.phone, m.sms_consent_at ] } }).to eq([ nil, nil ])
    expect(journal.map(&:first)).to eq(%w[visitor_book.phone_changed visit.sms_consent])
  end

  it "journal en échec : ni numéro ni accord modifiés, 422 avec un message lisible" do
    allow(Seuil::Audit).to receive(:record).and_call_original
    allow(Seuil::Audit).to receive(:record).with("visitor_book.phone_changed", any_args).and_raise(ActiveRecord::StatementInvalid, "journal indisponible")
    patch_phone(phone: "079 765 43 21")
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body["fields"]["phone"]).to include("rien n'a été modifié")
    expect(with_tenant(acme) { marie.reload.then { |m| [ m.phone, m.sms_consent_at.present? ] } }).to eq([ "+41790000000", true ])
  end

  it "source du numéro d'une visite gardée après un retrait (b1)" do
    participation = with_tenant(acme) do
      create(:visit_visitor, visit: create(:visit, site: hall, scheduled_at: 2.days.from_now), visitor: marie, sms_opt_in: true,
                             sms_phone: "+41791112233", sms_phone_source: "link")
    end
    delete "/app/visitors/#{marie.public_id}/sms_consent", as: :json
    expect(with_tenant(acme) { SmsConsent.visit_phone(participation.reload) }).to include(source: "link")
  end

  it "ancien numéro non E.164 masqué quand même ; carnet sans numéro en clair ; export RGPD avec la date de retrait ; message conforme à la règle" do
    with_tenant(acme) { marie.update_columns(phone: "0790000000") } # rubocop:disable Rails/SkipsModelValidations
    patch_phone(phone: "079 765 43 21")
    expect(journal.first.last["from"]).to eq("•• 00")
    get "/app/visitors", as: :json
    expect(response.parsed_body["visitors"].find { |v| v["public_id"] == marie.public_id }).not_to have_key("phone")
    expect(response.body).not_to include("797654321")
    export = with_tenant(acme) { DataSubject.new(marie.reload).export }
    expect(export[:sms_reminders_withdrawn_at]).to be_present
    patch_phone(phone: "pas un numéro")
    expect(response.parsed_body.dig("fields", "phone")).to include("079 123 45 67")
  end
end
