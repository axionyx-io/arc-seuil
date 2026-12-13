# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13 (e-mails par entité ET par langue ; contrôle qualité du 28/11, Axionyx 20h19), VIS-03,
# VIS-08, NOT-02.
# La langue choisie pour chaque visiteur à la création est gardée sur sa participation et sur son contact du carnet, et
# suivie par TOUS les envois de la visite : invitation (objet, corps, .ics), modification, annulation, rappel, lien.
RSpec.describe "Back-office : langue du visiteur suivie par tous ses envois (ADM-13)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:hans) { { first_name: "Hans", last_name: "Muster", email: "hans@muster.example", locale: "de" } }
  let(:jane) { { first_name: "Jane", last_name: "Doe", email: "jane@doe.example", locale: "en" } }

  before do
    map_groups!(acme)
    travel_to Time.zone.parse("2026-10-23 07:00")
    sign_in("a.martin")
  end

  after { travel_back }

  def book(visitors, **visit)
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:30",
                                           duration_min: 60, purpose: "Audit" }.merge(visit), visitors: visitors }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { Visit.find_by!(public_id: response.parsed_body.dig("visit", "public_id")) }
  end

  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def ics_of(mail) = MeetingMime.calendar(mail).decoded # V2-6 : partie en ligne, plus de .ics joint

  def body_of(mail) = (mail.text_part || mail).decoded

  it "envoie l'invitation en allemand (objet, corps, .ics) au visiteur DE et en anglais au visiteur EN d'une même visite" do
    visit = book([ hans, jane ])
    with_tenant(acme) do
      expect(visit.visit_visitors.order(:id).map(&:locale)).to eq(%w[de en])
      expect(Notification.where(template: "visitor_mailer.invitation").order(:id).pluck(:locale)).to eq(%w[de en])
    end
    mails = deliver_all.index_by { |m| m.to.first }
    de = mails.fetch("hans@muster.example")
    expect(de.subject).to start_with("Ihr Besuch bei")
    expect(body_of(de)).to include("Besuch")
    expect(ics_of(de)).to include("SUMMARY:Besuch bei")
    en = mails.fetch("jane@doe.example")
    expect(en.subject).to start_with("Your visit to")
    expect(ics_of(en)).to include("SUMMARY:Visit to")
  end

  it "mémorise la langue sur le contact du carnet et la reprend par défaut à la visite suivante (même e-mail)" do
    first = book([ hans ])
    contact = with_tenant(acme) { first.visit_visitors.sole.visitor }
    expect(contact.locale).to eq("de")
    get "/app/visitors/#{contact.public_id}"
    expect(response.parsed_body.dig("visitor", "locale")).to eq("de")
    # Visite suivante : langue non choisie à l'écran → celle mémorisée, pas celle de l'entité.
    again = book([ hans.except(:locale) ])
    with_tenant(acme) { expect(again.visit_visitors.sole.locale).to eq("de") }
    # Reprise par identifiant du carnet (« Réutiliser »), sans langue : idem.
    third = book([ { public_id: contact.public_id } ])
    with_tenant(acme) { expect(third.visit_visitors.sole.locale).to eq("de") }
  end

  it "envoie la modification dans la langue du visiteur (DE)" do
    visit = book([ hans ])
    deliver_all
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "2026-11-03 14:00" } }
    expect(response).to have_http_status(:ok)
    mail = deliver_all.sole
    expect(mail.subject).to start_with("Besuch bei").and include("geändert")
    expect(ics_of(mail)).to include("SUMMARY:Besuch bei")
  end

  it "envoie l'annulation dans la langue du visiteur (EN), même si l'entité est en français" do
    visit = book([ jane ])
    deliver_all
    delete "/app/visits/#{visit.public_id}"
    expect(response).to have_http_status(:ok)
    mail = deliver_all.sole
    expect(mail.subject).to start_with("Visit to").and include("cancelled")
    expect(ics_of(mail)).to include("METHOD:CANCEL")
  end

  it "envoie le rappel dans la langue du visiteur (DE)" do
    visit = book([ hans ])
    deliver_all
    with_tenant(acme) do
      participation = visit.visit_visitors.sole
      Notification.where(visit_id: visit.id).delete_all # aucun historique : seule la langue gardée décide
      VisitReminder.remind!(participation, Time.current, acme)
      expect(Notification.where(template: "visitor_mailer.reminder").sole.locale).to eq("de")
    end
    expect(deliver_all.sole.subject).to start_with("Erinnerung")
  end

  it "change la langue d'un visiteur à la modification, la mémorise sur son contact et n'accepte que les participations de la visite" do
    visit = book([ hans ])
    other = book([ jane ])
    deliver_all
    participation = with_tenant(acme) { visit.visit_visitors.sole }
    foreign = with_tenant(acme) { other.visit_visitors.sole }
    get "/app/visits/#{visit.public_id}"
    expect(response.parsed_body.dig("visit", "languages")).to eq([ { "participation" => participation.public_id, "name" => "Hans Muster", "locale" => "de" } ])
    patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "2026-11-03 14:00" },
                                                     locales: { participation.public_id => "en", foreign.public_id => "fr" } }
    expect(response.parsed_body["languages_changed"]).to eq(1)
    with_tenant(acme) do
      expect([ participation.reload.locale, participation.visitor.reload.locale, foreign.reload.locale ]).to eq(%w[en en en])
    end
    expect(deliver_all.sole.subject).to start_with("Visit to").and include("changed")
  end

  it "ignore une langue inconnue (repli sur celle de l'entité)" do
    visit = book([ hans.merge(locale: "xx", email: "x@muster.example") ])
    with_tenant(acme) { expect(visit.visit_visitors.sole.visitor_locale).to eq(acme.default_locale) }
  end

  it "propose les langues de l'entité et sa langue par défaut au formulaire" do
    get "/app/visits/new"
    expect(response.parsed_body).to include("locales" => acme.locales, "default_locale" => acme.default_locale)
  end
end
