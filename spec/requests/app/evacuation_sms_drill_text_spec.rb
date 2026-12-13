# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07 (SMS d'évacuation), URG-04 (mode exercice), NOT-04 (texte fixe sans nom). Relecture du PDF du
# 28/11 (ligne 3.10, lot C) : pendant un EXERCICE, le SMS reçu disait « ÉVACUATION en cours à <site> » sans le mot
# « exercice ». Le texte RÉELLEMENT remis (passerelle, aperçu de démonstration) d'un exercice commence par « EXERCICE »
# (ÜBUNG, DRILL) ; celui d'un vrai déclenchement reste inchangé.
RSpec.describe "Texte du SMS d'évacuation : exercice ou réel", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme ]) }

  def start!(drill:)
    post "/app/evacuations", params: { site: hall.public_id, drill: drill }, as: :json
    response.parsed_body.dig("evacuation", "public_id")
  end

  def run_job = SolidQueue::Job.where(class_name: "EvacuationSmsJob", finished_at: nil).each { |j| ActiveJob::Base.execute(j.arguments) && j.update!(finished_at: Time.current) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      visit = create(:visit, site: hall)
      visitor = create(:visitor, last_name: "Curie", phone: "079 123 45 67")
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: true)
      create(:check_in, visit: visit, site: hall, visitor: visitor)
    end
    sign_in("c.rossi")
  end

  it "exercice : le SMS remis commence par « EXERCICE » et dit que ce n'est pas une alerte réelle" do
    id = start!(drill: true)
    post "/app/evacuations/#{id}/sms", params: { drill_confirmed: true }, as: :json
    run_job
    body = Seuil::Adapters::Sms::Fake.deliveries.sole[:body]
    expect(body).to start_with("EXERCICE")
    expect(body).to include("Hall commun", "pas une alerte réelle")
    expect(body).not_to include("Curie")
  end

  it "vrai déclenchement : texte inchangé, sans le mot « exercice »" do
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    run_job
    body = Seuil::Adapters::Sms::Fake.deliveries.sole[:body]
    expect(body).to eq(I18n.t("sms.evacuation", site: "Hall commun", locale: :fr))
    expect(body).to start_with("ÉVACUATION en cours")
    expect(body).not_to match(/exercice/i)
  end

  it "dans les trois langues : EXERCICE, ÜBUNG, DRILL en tête pour un exercice, jamais pour un vrai déclenchement" do
    { fr: "EXERCICE", de: "ÜBUNG", en: "DRILL" }.each do |locale, word|
      drill = SmsText.render("sms.evacuation", { site: hall, drill: true }, locale: locale)
      real = SmsText.render("sms.evacuation", { site: hall }, locale: locale)
      expect(drill).to start_with(word)
      expect(drill.length).to be <= Seuil::Adapters::Sms::Base::MAX_LENGTH
      expect(real).not_to include(word)
    end
  end

  it "aperçu de démonstration (copie par e-mail) : celui d'un exercice ouvert le dit aussi" do
    allow(Seuil::Adapters).to receive(:demo_email_sms?).and_return(true)
    start!(drill: true)
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["sms_demo_preview"]).to start_with("EXERCICE")
  end
end
