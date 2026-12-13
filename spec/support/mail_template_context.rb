# frozen_string_literal: true

# Données et constructeurs de CHAQUE gabarit d'e-mail (Notifier::MAILERS), partagés par le contrôle NOT-04
# (spec/mailers/all_templates_minimal_content_spec.rb) et le contrôle G10 des 22 e-mails éditables
# (spec/mailers/all_templates_editable_spec.rb).
# Constructeur de chaque gabarit : paramètres du mailer et pièces jointes autorisées (types MIME).
NOT04_TEMPLATE_BUILDERS = {
  "HostMailer#visitor_arrived" => [ ->(ctx) { { check_in: ctx.check_in } }, [] ],
  "HostMailer#visitor_overstay" => [ ->(ctx) { { check_in: ctx.check_in } }, [] ],
  "HostMailer#approval_requested" => [ lambda { |ctx|
    ctx.participation
    { visit: ctx.visit }
  }, [] ],
  # Audit neutre du 26/11 : approbation annoncée au demandeur (lieu, heure, nombre de visiteurs ; aucun nom).
  "HostMailer#visit_approved" => [ lambda { |ctx|
    ctx.participation
    { visit: ctx.visit }
  }, [] ],
  "HostMailer#visit_refused" => [ lambda { |ctx|
    ctx.participation
    { visit: ctx.visit }
  }, [] ],
  # Audit neutre du 26/11 : annulation par le visiteur, nom seulement (comme l'avis d'arrivée).
  "HostMailer#visitor_cancelled" => [ ->(ctx) { { visit_visitor: ctx.participation } }, [] ],
  "VisitorMailer#invitation" => [ ->(ctx) { { visit_visitor: ctx.participation } }, %w[image/png text/calendar application/pdf] ],
  "VisitorMailer#updated" => [ ->(ctx) { { visit_visitor: ctx.participation } }, %w[image/png text/calendar] ],
  "VisitorMailer#cancelled" => [ ->(ctx) { { visit_visitor: ctx.participation } }, %w[text/calendar] ],
  # VIS-08 × VIS-16 : visite annoncée, modifiée, à confirmer ; ni QR ni agenda ni pièce jointe.
  "VisitorMailer#pending_change" => [ ->(ctx) { { visit_visitor: ctx.participation } }, [] ],
  "VisitorMailer#reminder" => [ ->(ctx) { { visit_visitor: ctx.participation } }, %w[image/png] ],
  "VisitorMailer#wifi" => [ ->(ctx) { { wifi_credential: ctx.wifi } }, %w[image/png] ],
  "AdminMailer#directory_sync_aborted" => [ ->(ctx) { { tenant: ctx.acme, deactivations: 3, active: 10 } }, [] ],
  # INT-09 / SECU-10 : alerte quatre yeux, nature du changement et domaine seulement (ni auteur, ni émetteur, ni secret).
  "AdminMailer#sso_changed" => [ ->(ctx) { { tenant: ctx.acme, change: "domain_added", domain: "acme.example", at: Time.current.iso8601 } }, [] ],
  # SECU-08 : identifiant du compte de secours verrouillé et heure seulement (ni adresse IP, ni mot de passe essayé).
  "AdminMailer#rescue_locked" => [ ->(ctx) { { tenant: ctx.acme, login: "secours", at: Time.current.iso8601 } }, [] ],
  # ADR-0029 : identifiant du compte suspendu, heure et durée seulement (ni adresse IP, ni code essayé).
  # Relecture de sécurité du 27/11 (M1) : avis d'enrôlement au titulaire, identifiant et heure seulement.
  "AdminMailer#two_factor_enrolled" => [ ->(ctx) { { tenant: ctx.acme, login: "a.martin", at: Time.current.iso8601 } }, [] ],
  "AdminMailer#two_factor_suspended" => [ ->(ctx) { { tenant: ctx.acme, login: "a.martin", at: Time.current.iso8601, minutes: 15 } }, [] ],
  "AdminMailer#scheduled_export" => [ lambda { |ctx|
    { scheduled_export: ctx.create(:scheduled_export, user: ctx.host), from: "2026-11-02", to: "2026-11-08" } # rendu sous la portée d'Acme
  }, [] ],
  "SecurityMailer#watchlist_alert" => [ ->(ctx) { { tenant: ctx.acme, count: 2, banned: true } }, [] ],
  "ReceptionMailer#auto_departures" => [ lambda do |ctx|
    ctx.hall.update!(auto_checkout_at: "20:00")
    { tenant: ctx.acme, site: ctx.hall, count: 3, day: "2026-11-12" }
  end, [] ],
  # OPT-01 : la référence d'envoi et la photo de l'étiquette ne sortent jamais par e-mail.
  "ParcelMailer#parcel_received" => [ ->(ctx) { { parcel: ctx.parcel } }, [] ],
  "ParcelMailer#parcel_reminder" => [ ->(ctx) { { parcel: ctx.parcel } }, [] ],
  # Refonte visuelle 27/11, point 18 (démonstration) : SMS remis par e-mail, texte du SMS (liste blanche SmsText), numéro
  # masqué et heure seulement ; jamais le nom, l'adresse ni le téléphone du visiteur.
  "DemoSmsMailer#sms" => [ lambda { |ctx|
    body = SmsText.render("sms.visit_reminder", { visit_visitor: ctx.participation }, locale: "fr")
    { sms_notification: ctx.create(:notification, channel: "sms", template: "sms.visit_reminder", recipient: "+41215555555", visit: ctx.visit,
                                                  status: "sent", simulated: true, demo_body: body) }
  }, [] ]
}.freeze

RSpec.shared_context "with every e-mail template" do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }
  let(:host) { with_tenant(acme) { create(:user, name: "David Favre", email: "d.favre@acme.example") } }
  let(:visitor) do
    with_tenant(acme) do
      create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA", email: "marie@radium.example", phone: "+41 21 555 55 55")
        .tap { |v| v.photo.attach(io: StringIO.new(fake_png), filename: "portrait-curie.png", content_type: "image/png") }
    end
  end
  let(:visit) do
    with_tenant(acme) do
      create(:visit, site: hall, host_user: host, purpose: "Négociation confidentielle", status: "arrived", scheduled_at: 1.day.from_now)
    end
  end
  let(:participation) { with_tenant(acme) { create(:visit_visitor, visit: visit, visitor: visitor) } }
  let(:check_in) { with_tenant(acme) { create(:check_in, visit: visit, visitor: visitor, site: hall, answers: { "vehicle" => "VD 123" }) } }
  let!(:signature) do # rubocop:disable RSpec/LetSetup -- piège NOT-04 : une signature existe, l'e-mail ne doit jamais la citer
    with_tenant(acme) do
      policy = create(:policy, kind: "internal", active: true, title_i18n: { "fr" => "Règlement interne", "de" => "Hausordnung", "en" => "House rules" })
      create(:signature, visitor: visitor, policy: policy, check_in: check_in, image_sha256: Digest::SHA256.hexdigest("trait-de-signature"))
    end
  end
  let(:parcel) do
    with_tenant(acme) do
      create(:parcel, site: hall, recipient_user: host, carrier: "Poste", reference: "VD 123")
        .tap { |p| p.label_photo.attach(io: StringIO.new(fake_png), filename: "portrait-curie.png", content_type: "image/png") }
    end
  end
  let(:wifi) { with_tenant(acme) { create(:wifi_credential, check_in: check_in, ssid: "Acme-Guest", password: "phrase-wifi", delivery: "email") } }
end
