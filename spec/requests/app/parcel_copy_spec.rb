# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : OPT-01, NOT-05, INT-03, V2-11 (Axionyx 02/12 : « l'hôte et l'accueil reçoivent le même mail. Est-ce
# que l'accueil ne devrait pas être simplement en copie ? »), décisions Q9, E4, E5 d'Axionyx.
# Réception et relance d'un colis : UN SEUL message, À = le destinataire, Cc = l'adresse d'accueil du site (à défaut, la
# personne qui a enregistré le colis) et le délégué ; destinataire sans adresse : l'accueil en « À », signalé dans le
# texte. Une seule ligne `notifications`, quota compté une fois. Preuve par les en-têtes du message remis (SMTP : enveloppe ;
# Microsoft 365 : MIME brut de Graph), et le Cc ne prend jamais l'adresse d'accueil d'une autre entité du même site.
RSpec.describe "Colis : un seul e-mail, accueil en copie (V2-11)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let!(:site) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  before do
    map_groups!(acme)
    map_groups!(globex)
  end

  def deliver_all
    ActionMailer::Base.deliveries.clear
    SolidQueue::Job.where(class_name: "NotificationDeliveryJob", finished_at: nil).find_each do |job|
      ActiveJob::Base.execute(job.arguments)
      job.update!(finished_at: Time.current)
    end
    ActionMailer::Base.deliveries.dup
  end

  def receive_parcel(recipient: "d.favre")
    post "/app/parcels", params: { site: site.public_id, recipient: recipient, carrier: "La Poste", reference: "99.00.123456.78" }
    expect(response).to have_http_status(:created)
  end

  def reception!(tenant, email) = site.site_tenant_for(tenant).update_settings!("reception_email" => email)

  def with_delegate!
    with_tenant(acme) do
      favre = User.find_by!(login: "d.favre")
      NotificationPreference.create!(user: favre, delegate_user: User.find_by!(login: "b.keller"), delegated_at: Time.current)
    end
  end

  it "réception : un seul message, À = destinataire, Cc = accueil du site et délégué ; une seule ligne, quota compté une fois" do
    %w[d.favre b.keller a.martin].each { |login| sign_in(login) } # comptes du destinataire et du délégué ; a.martin enregistre
    with_delegate!
    reception!(acme, "accueil@acme.example")
    reception!(globex, "accueil@globex.example") # autre entité du même site : jamais en copie d'un colis d'Acme
    receive_parcel
    rows = with_tenant(acme) { Notification.where(template: "parcel_mailer.parcel_received").to_a }
    expect(rows.map { |n| [ n.recipient, n.cc ] }).to eq([ [ "d.favre@acme.example", %w[accueil@acme.example b.keller@acme.example] ] ])
    mail = deliver_all.sole
    expect([ mail.to, mail.cc ]).to eq([ [ "d.favre@acme.example" ], %w[accueil@acme.example b.keller@acme.example] ])
    expect(mail.destinations).to contain_exactly("d.favre@acme.example", "accueil@acme.example", "b.keller@acme.example") # enveloppe SMTP
    expect(mail.encoded).not_to include("globex")
    expect(with_tenant(acme) { Notification.where(template: "parcel_mailer.parcel_received").count }).to eq(1) # une ligne, après envoi aussi
  end

  it "sans adresse d'accueil : la personne qui a enregistré le colis est en copie" do
    sign_in("a.martin")
    receive_parcel
    mail = deliver_all.sole
    expect([ mail.to, mail.cc ]).to eq([ [ "d.favre@acme.example" ], [ "a.martin@acme.example" ] ])
  end

  it "destinataire sans adresse : l'accueil devient le destinataire principal, et le texte le dit" do
    sign_in("d.favre")
    sign_in("a.martin")
    with_tenant(acme) { User.find_by!(login: "d.favre").update_columns(email: nil) } # rubocop:disable Rails/SkipsModelValidations
    reception!(acme, "accueil@acme.example")
    receive_parcel
    mail = deliver_all.sole
    expect([ mail.to, mail.cc ]).to eq([ [ "accueil@acme.example" ], nil ])
    expect(mail.text_part.decoded).to include("David Favre", "pas d'adresse")
    expect(CGI.unescapeHTML(mail.html_part.decoded)).to include("pas d'adresse")
  end

  it "relance : même règle, un seul message avec la copie" do
    sign_in("a.martin")
    reception!(acme, "accueil@acme.example")
    receive_parcel
    deliver_all
    travel 25.hours do
      expect(with_tenant(acme) { ParcelReminder.run! }).to eq(1)
      row = with_tenant(acme) { Notification.where(template: "parcel_mailer.parcel_reminder").sole }
      expect([ row.recipient, row.cc ]).to eq([ "d.favre@acme.example", [ "accueil@acme.example" ] ])
      mail = deliver_all.sole
      expect([ mail.to, mail.cc ]).to eq([ [ "d.favre@acme.example" ], [ "accueil@acme.example" ] ])
    end
  end

  it "l'écran Envois montre la copie, masquée" do
    sign_in("a.martin")
    reception!(acme, "accueil@acme.example")
    receive_parcel
    sign_in("b.keller")
    get "/app/admin/notifications", as: :json
    row = response.parsed_body["notifications"].find { |r| r["template"] == "parcel_mailer.parcel_received" }
    expect(row["cc"].sole).not_to include("accueil@acme.example")
    expect(row["cc"].sole).to end_with("acme.example")
  end

  it "Microsoft 365 : le Cc part dans le MIME brut de Graph sendMail" do
    config = { tenant_id: "contoso", client_id: "app", client_secret: "s", mailbox: "accueil@acme.example", timeout: 2 }
    stub_request(:post, %r{login\.microsoftonline\.com}).to_return(status: 200, body: { access_token: "t" }.to_json)
    send_url = "https://graph.microsoft.com/v1.0/users/accueil%40acme.example/sendMail"
    stub_request(:post, send_url).to_return(status: 202)
    mail = Mail.new(from: "accueil@acme.example", to: "d.favre@acme.example", cc: [ "accueil@acme.example" ], subject: "Colis", body: "x")
    Seuil::Adapters::Messaging::Microsoft365.new(config: config).deliver(mail)
    expect(a_request(:post, send_url).with { |req| Mail.new(Base64.strict_decode64(req.body)).cc == [ "accueil@acme.example" ] }).to have_been_made
  end
end
