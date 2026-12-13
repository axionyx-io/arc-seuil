# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03 (écran « Envois »), NOT-01, NOT-02, NOT-04, VIS-03, VIS-04, STA-06, RGPD-04.
# (ordre d'Axionyx du 28/11, lot C) : sur la démo, le présentateur ne pouvait lire AUCUN e-mail (boîte
# interne non exposée, « Envois » sans aperçu d'e-mail). En démonstration SEULEMENT, l'e-mail remis est gardé tel que reçu
# (objet, texte, noms des pièces jointes), CHIFFRÉ sur sa ligne (notifications.demo_body, comme le texte des SMS de
# démonstration), et « Envois » (administrateur) le montre. Hors démonstration : rien n'est gardé, rien n'est montré.
# Jamais l'alerte de la liste de surveillance ; l'export programmé d'un autre compte (lien de téléchargement) n'est montré
# qu'à son destinataire. Effacement d'une personne (RGPD-04) : le contenu part aussi des visites partagées.
RSpec.describe "Envois : lecture des e-mails de démonstration", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Acme — Lausanne", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visit) { with_tenant(acme) { create(:visit, site: hall, scheduled_at: 1.day.from_now) } }
  let(:participation) do
    with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, first_name: "Marie", last_name: "Curie", email: "marie@radium.example")) }
  end

  before { map_groups!(acme) }

  after { SolidQueue::Job.where(class_name: "NotificationDeliveryJob").delete_all }

  def deliver!(mailer:, action:, to:, params:, visit: nil)
    ActionMailer::Base.deliveries.clear
    with_tenant(acme) { Notifier.email(mailer: mailer, action: action, to: to, locale: "fr", visit: visit, params: params) }
    job = SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).order(:id).last
    job.update!(finished_at: Time.current)
    ActiveJob::Base.execute(job.arguments)
    ActionMailer::Base.deliveries.last
  end

  def invitation!
    deliver!(mailer: "VisitorMailer", action: "invitation", to: "marie@radium.example", visit: visit, params: { visit_visitor: participation })
  end

  def rows
    get "/app/admin/notifications", as: :json
    expect(response).to have_http_status(:ok)
    response.parsed_body["notifications"]
  end


  context "with demo mode (en démonstration)" do
    before { allow(Seuil::Demo).to receive(:enabled?).and_return(true) }

    it "l'invitation se lit dans Envois telle que reçue : objet, texte complet, pièces jointes (noms et types)" do
      mail = invitation!
      sign_in("b.keller")
      row = rows.find { |r| r["template"] == "visitor_mailer.invitation" }
      # Le texte brut (adresses) n'est jamais renvoyé avec des blocs.
      expect([ row["demo_mail"]["subject"], row["demo_mail"].key?("text") ]).to eq([ mail.subject, false ])
      expect(row["demo_mail"]["attachments"]).to match_array(mail.attachments.map { |a| { "filename" => a.filename, "type" => a.mime_type } })
      expect(row["recipient"]).to eq("m•••@radium.example") # destinataire toujours masqué
      # Comme reçu (lot fix2) : partie HTML ramenée à des blocs (texte, liens par libellé, images par texte alternatif) ;
      # aucune URL dans un texte affiché, liens http(s) seulement.
      blocks = row["demo_mail"]["blocks"]
      shown = blocks.flat_map { |b| b["parts"] }.map { |part| part["text"] || part["label"] || part["alt"] }.compact.join(" ")
      expect(shown).to include("Bonjour Marie Curie,", "Annuler ma venue", "QR code d'arrivée").and(satisfy { |t| !t.include?("http") })
      # Retour d'Axionyx 19h37 : liens PERSONNELS du visiteur ; l'aperçu ne renvoie que leur libellé, jamais l'adresse.
      links = blocks.flat_map { |b| b["parts"] }.select { |part| part["link"] }
      expect(links.map { |l| l["label"] }).to include("Annuler ma venue", "Choisir les SMS")
      expect(links.flat_map(&:keys).uniq).to match_array(%w[label link])
      expect(response.body).not_to include("/visit/", "http")
      stored = with_tenant(acme) { Notification.find_by!(template: "visitor_mailer.invitation") }
      raw = ActiveRecord::Base.connection.select_value("SELECT demo_body FROM notifications WHERE id = #{stored.id}")
      expect(raw).not_to include(mail.subject) # chiffré en base
    end

    it "jamais l'alerte de la liste de surveillance (aucun contenu gardé)" do
      deliver!(mailer: "SecurityMailer", action: "watchlist_alert", to: "d.favre@acme.example", params: { tenant: acme, count: 1, banned: false })
      expect(with_tenant(acme) { Notification.find_by!(template: "security_mailer.watchlist_alert").demo_body }).to be_nil
    end

    it "l'export programmé d'un autre compte n'est montré qu'à son destinataire" do
      owner = with_tenant(acme) { create(:user, email: "stats@acme.example") }
      export = with_tenant(acme) { create(:scheduled_export, user: owner) }
      deliver!(mailer: "AdminMailer", action: "scheduled_export", to: "stats@acme.example",
               params: { scheduled_export: export, from: "2026-11-16", to: "2026-11-22" })
      stored = with_tenant(acme) { Notification.find_by!(template: "admin_mailer.scheduled_export").demo_body }
      expect(stored).to include("Télécharger l'export") # gardé tel que reçu…
      expect(stored).not_to include("/app/export_links") # …sans l'adresse personnelle
      sign_in("b.keller")
      row = rows.find { |r| r["template"] == "admin_mailer.scheduled_export" }
      expect(row).not_to have_key("demo_mail")
      expect(response.body).not_to include("/app/export_links")
      own = with_tenant(acme) { Notification.find_by!(template: "admin_mailer.scheduled_export") }
      # Son destinataire, lui, le lit ; sans adresse (aucun lien ouvert depuis l'aperçu).
      expect(DemoMail.preview(own, owner)["subject"]).to start_with("Export des statistiques")
      expect(DemoMail.preview(own, owner).to_json).not_to include("/app/export_links")
    end

    it "effacement d'une personne (RGPD-04) : le contenu de l'e-mail d'une visite partagée part aussi" do
      invitation!
      other = with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: create(:visitor, last_name: "Meitner", email: "lise@radium.example")) }
      deliver!(mailer: "VisitorMailer", action: "invitation", to: "lise@radium.example", visit: visit, params: { visit_visitor: other })
      expect(with_tenant(acme) { Notification.where(visit_id: visit.id).where.not(demo_body: nil).count }).to eq(2)
      with_tenant(acme) { DataSubject.new(participation.visitor).erase! }
      expect(with_tenant(acme) { Notification.where(visit_id: visit.id).where.not(demo_body: nil).count }).to eq(0)
    end

    it "réservé à l'administrateur : l'accueil n'ouvre pas Envois" do
      invitation!
      sign_in("a.martin")
      get "/app/admin/notifications", as: :json
      expect(response).to have_http_status(:forbidden)
    end
  end

  context "without demo mode (hors démonstration)" do
    before { allow(Seuil::Demo).to receive(:enabled?).and_return(false) }

    it "rien n'est gardé ni montré" do
      mail = invitation!
      expect(with_tenant(acme) { Notification.find_by!(template: "visitor_mailer.invitation").demo_body }).to be_nil
      sign_in("b.keller")
      expect(rows.map { |r| r.key?("demo_mail") }.uniq).to eq([ false ])
      expect(response.body).not_to include(mail.subject)
    end
  end
end
