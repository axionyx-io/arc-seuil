# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, RGPD-02 (carnets d'adresses étanches). Base+1, doublon « Ada » (geste A+B+C b5a666f1 du
# 07/12, point 4 ; qualifié 07h31, tranché par Axionyx 08h31, option (a)) : la réception (visits.create_any) qui
# pré-enregistre un visiteur ne voit QUE le carnet partagé ; la fiche du même visiteur dans le carnet PERSONNEL d'un hôte
# lui reste invisible, elle n'est ni reprise, ni complétée, ni modifiée : une fiche partagée est créée à côté. C'est voulu
# (carnets étanches) ; un rapprochement dans les carnets personnels serait une décision produit (option (b), Axionyx).
# Rapprochement dans le carnet où la saisie est rangée : même nom ET même e-mail quand un e-mail est saisi, sinon même nom
# ET même entreprise.
RSpec.describe "Back-office : rapprochement d'un visiteur, carnets étanches (doublon Ada, base+1)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults!.first } }
  let(:ada) { { first_name: "Ada", last_name: "Lovelace", company: "Analytical Engines Ltd", email: "ada@engines.example" } }
  let(:favre) { User.find_by!(login: "d.favre") }

  before { map_groups!(acme) }

  def book(visitor, host: nil)
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: visitor_type.public_id, scheduled_at: "2026-11-02 10:30",
                                           duration_min: 60, purpose: "Réunion", host: host }, visitors: [ visitor ] }
    expect(response).to have_http_status(:created)
    with_tenant(acme) { Visit.find_by!(public_id: response.parsed_body.dig("visit", "public_id")).visitors.sole }
  end

  it "la réception ne reprend jamais la fiche du carnet personnel d'un hôte : fiche partagée à côté, la personnelle intacte" do
    sign_in("d.favre")
    personal = book(ada)
    expect(personal.owner_user).to eq(favre)
    before = with_tenant(acme) { personal.reload.attributes.except("updated_at") }

    sign_in("a.martin")
    shared = book(ada.merge(phone: "+41 79 123 45 67"), host: "d.favre")
    with_tenant(acme) do
      expect(shared.id).not_to eq(personal.id)
      expect(shared.owner_user_id).to be_nil # carnet partagé
      expect(personal.reload.attributes.except("updated_at")).to eq(before) # ni reprise, ni complétée (téléphone)
      expect(Visitor.with_name("Lovelace", "Ada").count).to eq(2) # nom chiffré : recherche par name_normalized (règle 3)
    end

    # Même personne une 2e fois par la réception : la fiche PARTAGÉE est reprise, aucune 3e fiche.
    again = book(ada, host: "d.favre")
    expect(again.id).to eq(shared.id)
    # Et l'hôte retrouve toujours la sienne, dans son carnet.
    sign_in("d.favre")
    expect(book(ada).id).to eq(personal.id)
    with_tenant(acme) { expect(Visitor.with_name("Lovelace", "Ada").count).to eq(2) }
  end

  it "dans le carnet où la saisie est rangée : même nom ET même e-mail ; sans e-mail, même nom ET même entreprise" do
    sign_in("a.martin")
    first = book(ada, host: "d.favre")
    expect(book(ada.merge(email: "autre@engines.example"), host: "d.favre").id).not_to eq(first.id) # même nom, autre e-mail
    without_email = book(ada.except(:email).merge(first_name: "Augusta"), host: "d.favre")
    expect(book(ada.except(:email).merge(first_name: "Augusta"), host: "d.favre").id).to eq(without_email.id) # nom + entreprise
    expect(book(ada.except(:email).merge(first_name: "Augusta", company: "Autre SA"), host: "d.favre").id)
      .not_to eq(without_email.id)
  end
end
