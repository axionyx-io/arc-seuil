# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-13 (contrôle qualité du 28/11, Axionyx 20h19), VIS-08, VIS-16.
# La langue gardée du visiteur suit AUSSI les e-mails de VIS-08 × VIS-16 (fusion de lot4/fix2-i3) : « Visite modifiée,
# à confirmer » à la remise en attente et « Visite modifiée » à la ré-approbation partent dans sa langue, pas dans celle
# de l'entité.
RSpec.describe "Langue du visiteur : visite modifiée à ré-approuver (ADM-13, VIS-08, VIS-16)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(requires_approval: true) } } }
  let(:day) { 3.days.from_now.in_time_zone("Europe/Zurich").to_date }

  before do
    map_groups!(acme)
    %w[b.keller d.favre].each { |login| sign_in(login) && delete("/app/session") }
  end

  after { SolidQueue::Job.where(class_name: "NotificationDeliveryJob").delete_all }

  def as(login)
    sign_in(login)
    yield
  ensure
    delete "/app/session"
  end

  def delivered
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).order(:id).each do |job|
      job.update!(finished_at: Time.current)
      ActiveJob::Base.execute(job.arguments)
    end
    ActionMailer::Base.deliveries.select { |m| m.to == [ "hans@muster.example" ] }
  end

  def templates = with_tenant(acme) { Notification.where("template LIKE 'visitor_mailer.%'").order(:id).pluck(:template, :locale) }

  it "envoie l'avis « à confirmer » puis la « Visite modifiée » de la ré-approbation en allemand" do
    as("d.favre") do
      post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: "#{day.iso8601} 09:30" },
                                    visitors: [ { first_name: "Hans", last_name: "Muster", email: "hans@muster.example", locale: "de" } ] }, as: :json
    end
    visit = with_tenant(acme) { Visit.order(:id).last }
    as("b.keller") { post "/app/approvals/#{visit.public_id}/approve", as: :json }
    expect(delivered.sole.subject).to start_with("Ihr Besuch bei")

    as("d.favre") { patch "/app/visits/#{visit.public_id}", params: { visit: { scheduled_at: "#{day.iso8601} 11:00" } }, as: :json }
    expect(templates.last).to eq([ "visitor_mailer.pending_change", "de" ])
    expect(delivered.sole.subject).to start_with("Besuch bei").and include("geändert")

    as("b.keller") { post "/app/approvals/#{visit.public_id}/approve", as: :json }
    expect(templates.last).to eq([ "visitor_mailer.updated", "de" ])
    mail = delivered.sole
    expect(mail.subject).to start_with("Besuch bei").and include("geändert")
    expect(MeetingMime.calendar(mail).decoded).to include("SUMMARY:Besuch bei")
  end
end
