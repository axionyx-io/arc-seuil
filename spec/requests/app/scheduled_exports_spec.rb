# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-06 (exports programmés envoyés par e-mail) : programmation par l'administrateur ; à
# l'échéance, un e-mail SANS pièce jointe porte un lien signé (NOT-04, SECU-09) ; le lien ne s'ouvre qu'à la session de
# son destinataire (ni sans session, ni pour un autre lecteur des statistiques), 3 fois et 7 jours au plus ; chaque génération et chaque téléchargement sont journalisés.
RSpec.describe "Exports programmés (STA-06)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    %w[b.keller d.favre].each { |login| sign_in(login) && delete("/app/session") }
  end

  def admin = User.find_by!(login: "b.keller")

  def schedule!(frequency)
    sign_in("b.keller")
    post "/app/scheduled_exports", params: { scheduled_export: { frequency: frequency } }, as: :json
    expect(response).to have_http_status(:created)
    with_tenant(acme) { ScheduledExport.find_by!(public_id: response.parsed_body.dig("scheduled_export", "id")) }
  end

  # Rend l'e-mail tel que la file le remet, et l'adresse du lien.
  def deliver_export_email
    notification = with_tenant(acme) { Notification.where(template: "admin_mailer.scheduled_export").order(:id).last }
    job = SolidQueue::Job.where(class_name: "NotificationDeliveryJob").order(:id).last
    ActionMailer::Base.deliveries.clear
    ActiveJob::Base.execute(job.arguments)
    mail = ActionMailer::Base.deliveries.sole
    [ notification, mail, URI(mail.text_part.decoded[%r{https?://\S+/app/export_links\S+}]).request_uri ]
  end

  it "envoie le lundi un lien vers l'export de la semaine passée, sans pièce jointe, une fois par période" do
    schedule!("weekly")
    monday = Date.current.next_occurring(:monday)
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: monday - 1) } # dimanche : l'avant-dernière semaine est due
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: monday) } # lundi : la semaine qui vient de finir
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: monday) } # déjà envoyée
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: monday + 3) } # rattrapage en semaine : rien de plus
    expect(with_tenant(acme) { Notification.where(template: "admin_mailer.scheduled_export").count }).to eq(2)
    notification, mail, = deliver_export_email
    expect(notification.recipient).to eq(admin.email)
    expect(mail.attachments).to be_empty
    expect(mail.subject).to include(I18n.l(monday - 7, locale: :fr), I18n.l(monday - 1, locale: :fr))
    audits = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "export.created" && e.after_data["scheduled"] }
    expect(audits.size).to eq(2)
  end

  it "n'ouvre le lien qu'à la session de son destinataire, 3 fois au plus, puis plus jamais" do
    schedule!("monthly")
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: Date.current.beginning_of_month) }
    _, _, path = deliver_export_email
    sign_in("d.favre")
    get path
    expect(response).to have_http_status(:forbidden) # sans stats.read
    delete "/app/session"
    sign_in("b.keller")
    3.times do
      get path
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/csv")
    end
    get path
    expect(response).to have_http_status(:gone)
    get path.sub(/token=[^&]+/, "token=inconnu")
    expect(response).to have_http_status(:not_found)
  end

  it "exige la session de SON destinataire : un e-mail transféré ne suffit pas, ni un autre lecteur des statistiques" do
    schedule!("weekly")
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: Date.current.beginning_of_week) }
    _, _, path = deliver_export_email
    delete "/app/session"
    get path # sans session : le lien seul n'ouvre rien
    expect(response.status).to be_in([ 302, 401 ])
    expect(response.media_type).not_to eq("text/csv")
    other = sign_in("d.favre")
    with_tenant(acme) do # un autre compte de l'entité qui lit aussi les statistiques
      role = Role.create!(tenant: acme, key: "lecteur_stats", name_i18n: { "fr" => "Lecteur" }, permissions: [ Seuil::Permissions::STATS_READ ])
      RoleAssignment.create!(user: other, role: role, source: "manual")
    end
    get path
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { ExportLink.sole.uses_left }).to eq(ExportLink::USES) # aucun usage consommé
  end

  it "refuse un lien expiré, même jamais ouvert, et le retire au passage suivant du job" do
    schedule!("weekly")
    with_tenant(acme) { ScheduledExportsJob.perform_now(today: Date.current.beginning_of_week) }
    _, _, path = deliver_export_email
    travel(ExportLink::TTL + 1.minute) do
      sign_in("b.keller")
      get path
      expect(response).to have_http_status(:gone)
      expect(response.body).to be_empty
      with_tenant(acme) { ScheduledExportsJob.perform_now(today: Date.current - 7) } # même période : rien de nouveau
      expect(with_tenant(acme) { ExportLink.count }).to eq(0)
    end
  end

  it "ne programme pas plus de 5 exports par administrateur, et ne montre que les siens" do
    5.times { schedule!("weekly") && delete("/app/session") }
    sign_in("b.keller")
    post "/app/scheduled_exports", params: { scheduled_export: { frequency: "weekly" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/scheduled_exports", params: { scheduled_export: { frequency: "daily" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    get "/app/scheduled_exports", as: :json
    expect(response.parsed_body["scheduled_exports"].size).to eq(5)
  end
end
