# frozen_string_literal: true

# Contrats des adaptateurs (ADR-0011), exécutés contre chaque implémentation disponible.

RSpec.shared_examples "un adaptateur de contrôle d'accès" do
  it "crée une personne, émet un badge actif, le révoque et répond à la sonde" do
    person = adapter.create_person(first_name: "Anne", last_name: "Martin", company: "Globex SA")
    expect(person.external_ref).to be_present
    badge = adapter.issue_badge(person.external_ref, access_profile: "visitor", valid_until: 4.hours.from_now)
    expect(badge).to be_active
    expect(badge.access_profile).to eq("visitor")
    expect(adapter.status(badge)).to be_active
    revoked = adapter.revoke_badge(badge)
    expect(revoked).not_to be_active
    expect(adapter.status(badge).status).to eq("revoked")
    expect(adapter).to be_healthy
  end

  it "refuse un badge pour une personne inconnue" do
    expect { adapter.issue_badge("inconnu", access_profile: "visitor", valid_until: 1.hour.from_now) }
      .to raise_error(Seuil::Adapters::AccessControl::Base::Error)
  end
end

RSpec.shared_examples "un adaptateur Wi-Fi" do
  it "crée un identifiant invité borné dans le temps, révocable, au format WIFI: exploitable" do
    cred = adapter.create_guest(label: "Anne Martin", valid_from: Time.current, valid_until: 3.hours.from_now)
    expect(cred.ssid).to be_present
    expect(cred.username).to be_present
    expect(cred.password.length).to be >= 8
    expect(cred.valid_until).to be > cred.valid_from
    expect(adapter.revoke_guest(cred.external_id)).to be(true)
    expect(adapter.revoke_guest(cred.external_id)).to be(false)
    expect { adapter.create_guest(label: "x", valid_from: Time.current, valid_until: 1.hour.ago) }
      .to raise_error(Seuil::Adapters::Wifi::Base::Error)
    expect(adapter).to be_healthy
  end
end

RSpec.shared_examples "un adaptateur d'impression" do
  it "liste les imprimantes d'un site, imprime un PDF et refuse un PDF vide" do
    site = Struct.new(:name).new("Hall commun")
    printers = adapter.printers(site)
    expect(printers).not_to be_empty
    job = adapter.print_label(StringIO.new("%PDF-1.4 fake"), printer: printers.first)
    expect(job.id).to be_present
    expect(adapter.status(job).status).to eq(job.status)
    expect { adapter.print_label(StringIO.new(""), printer: printers.first) }.to raise_error(Seuil::Adapters::Printing::Base::Error)
    expect(adapter).to be_healthy
  end
end

RSpec.shared_examples "un adaptateur SMS" do
  it "envoie un SMS court et refuse un numéro ou un message invalide" do
    ref = adapter.send_sms(to: "+41 79 000 00 00", body: "Votre accès Wi-Fi : voir e-mail.")
    expect(ref.status).to eq("sent")
    expect(adapter.status(ref).status).to eq("sent")
    expect { adapter.send_sms(to: "abc", body: "x") }.to raise_error(Seuil::Adapters::Sms::Base::Error)
    expect { adapter.send_sms(to: "+41790000000", body: " ") }.to raise_error(Seuil::Adapters::Sms::Base::Error)
    expect(adapter).to be_healthy
  end
end

RSpec.shared_examples "un adaptateur de messagerie" do
  it "remet un message et refuse un message sans destinataire" do
    mail = Mail.new(from: "seuil@acme.example", to: "visiteur@exemple.example", subject: "Invitation", body: "Bonjour")
    ref = adapter.deliver(mail)
    expect(ref.to).to eq([ "visiteur@exemple.example" ])
    expect(ref.status).to eq("sent")
    expect(adapter.status(ref).status).to be_in(%w[sent bounced])
    expect { adapter.deliver(Mail.new(subject: "sans destinataire")) }.to raise_error(Seuil::Adapters::Messaging::Base::Error)
  end
end

RSpec.shared_examples "un adaptateur intranet" do
  it "publie une annonce, l'expose dans le flux, la retire, et refuse une annonce sans titre" do
    announcement = Seuil::Adapters::Intranet::Announcement.new(id: "A-1", title: "Visite Globex SA", starts_at: 1.day.from_now,
                                                                site: "Hall commun", company: "Globex SA", tenant: "acme")
    ref = adapter.publish(announcement)
    expect(ref.status).to eq("published")
    expect(adapter.feed[:items].map { |i| i[:title] }).to include("Visite Globex SA")
    expect(adapter.unpublish(ref).status).to eq("removed")
    expect(adapter.feed[:items]).to be_empty
    expect { adapter.publish(announcement.with(title: " ")) }.to raise_error(Seuil::Adapters::Intranet::Base::Error)
  end
end

# Exigences couvertes : INT-10 (contrat partagé des adaptateurs Teams).
RSpec.shared_examples "un adaptateur Teams" do
  it "poste un message court à une adresse Microsoft 365 et refuse un destinataire ou un message invalide" do
    expect(adapter.post(recipient: "d.favre@acme.example", text: "Marie Curie est arrivée.").status).to eq("sent")
    expect { adapter.post(recipient: "pas-une-adresse", text: "x") }.to raise_error(Seuil::Adapters::Teams::Base::Error)
    expect { adapter.post(recipient: "d.favre@acme.example", text: " ") }.to raise_error(Seuil::Adapters::Teams::Base::Error)
    expect(adapter).to be_healthy
  end
end
