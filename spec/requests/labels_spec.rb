# frozen_string_literal: true

require "rails_helper"

# Étiquettes (REC-07, INT-06, REC-10) : kiosque (jeton de sortie, 10 minutes après l'arrivée), poste d'accueil
# (réimpression), imprimante de serveur.
RSpec.describe "Étiquettes visiteur (REC-07, INT-06)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:kiosk) { create(:kiosk, site: site) }
  let(:labelled_type) { with_tenant(acme) { create(:visitor_type, print_label: true) } }
  let(:check_in) do
    with_tenant(acme) { create(:check_in, visit: create(:visit, site: site, visitor_type: labelled_type), site: site) }
  end

  before { map_groups!(acme) }

  def label_actions(tenant = acme) = CrossTenant::AuditTrail.events_for(tenant).select { |e| e.action == "label.printed" }

  describe "au kiosque" do
    before { post "/kiosk/activate", params: { code: kiosk.issue_activation_code! } }

    it "ne rend plus l'étiquette passé 10 minutes après l'arrivée (jeton du badge), la réception gardant la réimpression" do
      token = QrToken.departure(check_in)
      travel(KioskApp::LabelsController::PRINT_WINDOW + 1.minute) do
        get "/kiosk/label", params: { tenant: acme.public_id, token: token }
        expect(response).to have_http_status(:not_found)
      end
    end

    it "rend le PDF de l'étiquette pour le jeton de sortie du récapitulatif, sans cache, et le journalise" do
      get "/kiosk/label", params: { tenant: acme.public_id, token: QrToken.departure(check_in) }
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/pdf")
      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(label_actions.last.after_data).to eq("origin" => "kiosk", "adapter" => "browser")
    end

    it "refuse un jeton d'arrivée, un jeton d'une autre entité, un passage clos ou d'un autre site (404 neutre)" do
      vv = with_tenant(acme) { create(:visit_visitor, visit: check_in.visit) }
      get "/kiosk/label", params: { tenant: acme.public_id, token: QrToken.arrival(vv, origin: "invitation") }
      expect(response).to have_http_status(:not_found)
      globex_check_in = with_tenant(globex) { create(:check_in) }
      get "/kiosk/label", params: { tenant: acme.public_id, token: QrToken.departure(globex_check_in) }
      expect(response).to have_http_status(:not_found)
      elsewhere = with_tenant(acme) { create(:check_in, visit: create(:visit), site: create(:site, tenants: [ acme ])) }
      get "/kiosk/label", params: { tenant: acme.public_id, token: QrToken.departure(elsewhere) }
      expect(response).to have_http_status(:not_found)
      check_in.update!(left_at: Time.current)
      get "/kiosk/label", params: { tenant: acme.public_id, token: QrToken.departure(check_in) }
      expect(response).to have_http_status(:not_found)
      expect(label_actions).to be_empty
    end

    it "propose « Imprimer mon badge » au récapitulatif seulement pour un type qui le prévoit (impression navigateur)" do
      with_tenant(acme) do
        visit = create(:visit, site: site, visitor_type: labelled_type, scheduled_at: Time.current)
        vv = create(:visit_visitor, visit: visit)
        post "/kiosk/arrivals", params: { tenant: acme.public_id, token: QrToken.arrival(vv, origin: "invitation") }
      end
      expect(response.parsed_body["label_url"]).to start_with("/kiosk/label?")
      plain = with_tenant(acme) { create(:visit_visitor, visit: create(:visit, site: site, scheduled_at: Time.current)) }
      post "/kiosk/arrivals", params: { tenant: acme.public_id, token: QrToken.arrival(plain, origin: "invitation") }
      expect(response.parsed_body["label_url"]).to be_nil
    end
  end

  describe "au poste d'accueil" do
    it "réimprime l'étiquette pour la réception, refuse l'hôte et un passage d'une autre entité" do
      sign_in("a.martin")
      get "/app/check_ins/#{check_in.public_id}/label"
      expect(response.media_type).to eq("application/pdf")
      expect(label_actions.last.after_data["origin"]).to eq("desk")
      globex_check_in = with_tenant(globex) { create(:check_in) }
      get "/app/check_ins/#{globex_check_in.public_id}/label"
      expect(response).to have_http_status(:not_found)
      delete "/app/session"
      sign_in("d.favre")
      get "/app/check_ins/#{check_in.public_id}/label"
      expect(response).to have_http_status(:forbidden)
    end
  end

  it "met en file l'impression sur une imprimante de serveur et la journalise (INT-06)" do
    printer = Seuil::Adapters::Printing::Fake.new # imprimante de serveur (IPP quand Q3 l'indiquera)
    allow(Seuil::Adapters).to receive(:name_for).and_call_original
    allow(Seuil::Adapters).to receive(:name_for).with(:printing, tenant: acme).and_return("fake")
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:printing, tenant: acme).and_return(printer)
    with_tenant(acme) { ArrivalRecorder.print_label!(check_in) }
    job = SolidQueue::Job.where(class_name: "LabelPrintJob", finished_at: nil).last
    expect(job).to be_present
    with_tenant(acme) { LabelPrintJob.perform_now(check_in, "auto") }
    expect(label_actions.last.after_data).to eq("origin" => "auto", "adapter" => "fake", "status" => "printed")
  ensure
    SolidQueue::Job.where(class_name: "LabelPrintJob").delete_all
  end
end
