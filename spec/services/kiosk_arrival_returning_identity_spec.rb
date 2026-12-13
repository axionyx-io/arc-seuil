# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-05, V2-14 (revue de code du parcours V2-14, point p14-a) : avec le jeton « returning » du
# lot A, la fiche du jeton complète SEULEMENT les champs standard laissés vides ; un prénom ou une entreprise tapés ne
# sont jamais écrasés, le numéro n'est jamais prêté. Un nom ou un e-mail tapés doivent toujours désigner la même fiche
# (sinon le jeton ne prête rien). Règle tranchée par Axionyx le 07/12 15h54 (ReturningIdentity). e6-r1 (Axionyx 07/12
# 18h00) : un PRÉNOM tapé différent de celui de la fiche se traite comme le nom — jamais un passage au prénom d'un autre.
RSpec.describe KioskArrival do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, tenants: [ acme ]) }
  let(:visitor_type) { with_tenant(acme) { VisitorType.install_defaults! && VisitorType.find_by!(key: "visitor") } }
  let(:fiche) do
    with_tenant(acme) { create(:visitor, first_name: "Léa", last_name: "Habituée", email: "lea@globex.example", company: "Globex SA", phone: "+41790000000") }
  end

  def replay(answers)
    with_tenant(acme) { described_class.replay_for(site: site, visitor_type: visitor_type, answers: answers, returning: fiche) }
  end

  it "jeton seul : la fiche du jeton remplit l'identité vide et « déjà venu » est vrai" do
    result, form, strong, = replay({})
    expect(form.identity).to include("first_name" => "Léa", "last_name" => "Habituée", "email" => "lea@globex.example", "company" => "Globex SA")
    expect(form.identity["phone"]).to be_blank # jamais le numéro de la fiche (décision 23h18)
    expect(strong).to eq(fiche)
    expect(result.kiosk_facts[:returning]).to be(true)
  end

  it "entreprise tapée : gardée, jamais écrasée par la fiche ; les champs vides viennent de la fiche" do
    result, form, strong, = replay({ "company" => "Initech SA" })
    expect(form.identity).to include("company" => "Initech SA", "first_name" => "Léa", "last_name" => "Habituée", "email" => "lea@globex.example")
    expect(strong).to eq(fiche)
    expect(result.kiosk_facts[:returning]).to be(true)
  end

  it "prénom tapé différent de la fiche (e6-r1) : le jeton ne prête rien, le passage porte ce qui a été tapé" do
    result, form, strong, = replay({ "first_name" => "Léana" })
    expect(form.identity["first_name"]).to eq("Léana")
    expect(form.identity.values_at("last_name", "email", "company")).to all(be_blank) # rien de la fiche
    expect(strong).to be_nil
    expect(result.kiosk_facts[:returning]).to be(false)
  end

  it "même prénom tapé, à la casse et aux accents près : le jeton est gardé, la fiche remplit le reste" do
    result, form, strong, = replay({ "first_name" => " LEA " })
    expect(form.identity).to include("last_name" => "Habituée", "email" => "lea@globex.example")
    expect(strong).to eq(fiche)
    expect(result.kiosk_facts[:returning]).to be(true)
  end

  it "prénom différent avec le nom et l'e-mail de la fiche (e6-r1) : le jeton ne prête rien" do
    result, _form, strong, = replay({ "first_name" => "Ina", "last_name" => "Habituée", "email" => "lea@globex.example" })
    expect(strong).not_to eq(fiche)
    expect(result.kiosk_facts[:returning]).to be(false)
  end

  it "nom ou e-mail tapés d'une autre personne : le jeton ne prête rien (ni fiche, ni « déjà venu »)" do
    result, form, strong, = replay({ "first_name" => "Ina", "last_name" => "Connue", "email" => "ina@globex.example" })
    expect(form.identity).to include("first_name" => "Ina", "last_name" => "Connue", "email" => "ina@globex.example")
    expect(form.identity["company"]).to be_blank
    expect(strong).to be_nil
    expect(result.kiosk_facts[:returning]).to be(false)
  end
end
