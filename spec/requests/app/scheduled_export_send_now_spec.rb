# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-06, SECU-08
# Simulation démo, consigne d'Axionyx du 27/11 : sur l'instance de démonstration SEULEMENT, « Envoyer maintenant » fait
# partir l'export programmé tout de suite (même chemin que le job du lundi : e-mail avec un lien, jamais le fichier),
# marqué « envoi anticipé (démonstration) », sans dérégler le calendrier. Ailleurs : introuvable.
RSpec.describe "Export programmé envoyé maintenant (démonstration)", :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    map_groups!(acme)
    Seuil::Demo.reset!
  end

  after { Seuil::Demo.reset! }

  def schedule!
    sign_in("b.keller")
    post "/app/scheduled_exports", params: { scheduled_export: { frequency: "weekly" } }, as: :json
    response.parsed_body.dig("scheduled_export", "id")
  end

  it "envoie aussitôt le lien de la semaine passée, marqué démonstration, sans toucher au calendrier" do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    id = schedule!
    get "/app/scheduled_exports", as: :json
    expect(response.parsed_body).to include("demo" => true)
    post "/app/scheduled_exports/#{id}/send_now", as: :json
    expect(response).to have_http_status(:accepted), response.body
    expect(response.parsed_body.dig("scheduled_export", "last_run_at")).to be_present
    notification = with_tenant(acme) { Notification.where(template: "admin_mailer.scheduled_export").sole }
    expect(notification).to have_attributes(status: "queued", recipient: User.find_by!(login: "b.keller").email)
    ActionMailer::Base.deliveries.clear
    ActiveJob::Base.execute(SolidQueue::Job.where(class_name: "NotificationDeliveryJob").order(:id).last.arguments)
    mail = ActionMailer::Base.deliveries.sole
    expect(mail.attachments).to be_empty
    expect(mail.text_part.decoded).to include("démonstration", "/app/export_links")
    expect(with_tenant(acme) { ScheduledExport.sole.due_period(Date.current.next_occurring(:monday)) }).to be_present
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("export.created")
  end

  it "est introuvable hors démonstration" do
    id = schedule!
    get "/app/scheduled_exports", as: :json
    expect(response.parsed_body["demo"]).to be(false)
    post "/app/scheduled_exports/#{id}/send_now", as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { Notification.where(template: "admin_mailer.scheduled_export").count }).to eq(0)
  end

  it "refuse en démonstration l'export d'une autre entité (404), sans rien envoyer" do
    globex = create(:tenant, :globex)
    other = with_tenant(globex) { create(:scheduled_export) }
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    schedule!
    post "/app/scheduled_exports/#{other.public_id}/send_now", as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(globex) { Notification.count }).to eq(0)
  end

  # (ordre d'Axionyx du 28/11, lot C) : « Envoyer maintenant (démonstration) » n'avait aucune limite de
  # débit côté serveur (seul le bouton était désactivé pendant l'appel). Trois envois par UTILISATEUR et par 10 minutes :
  # une nouvelle session du même compte ne remet pas le compteur à zéro ; un autre compte n'est pas touché.
  it "limite à 3 envois par utilisateur et par 10 minutes : le 4e répond 429 avec le délai", :frozen_clock do
    allow(Seuil::Demo).to receive(:enabled?).and_return(true)
    id = schedule!
    3.times do
      post "/app/scheduled_exports/#{id}/send_now", as: :json
      expect(response).to have_http_status(:accepted), response.body
    end
    post "/app/scheduled_exports/#{id}/send_now", as: :json
    expect(response).to have_http_status(:too_many_requests)
    # Délai RESTANT de la fenêtre de 10 minutes (lot RELIQUAT R1), redit en en-tête.
    remaining = [ 600 - (Time.now.to_i % 600), 1 ].max
    expect(response.parsed_body).to include("error" => "too_many_requests", "retry_after" => remaining)
    expect(response.headers["retry-after"]).to eq(remaining.to_s)
    expect(with_tenant(acme) { Notification.where(template: "admin_mailer.scheduled_export").count }).to eq(3)

    sign_in("b.keller") # nouvelle session, même compte : toujours limité
    post "/app/scheduled_exports/#{id}/send_now", as: :json
    expect(response).to have_http_status(:too_many_requests)
  end
end
