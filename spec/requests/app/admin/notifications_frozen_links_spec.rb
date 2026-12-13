# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-03, NOT-02 : après un recalage du jeu de
# démonstration, un e-mail du jeu gelé d'une visite PARTIE garde ses liens d'origine, échus ; « Envois » le dit
# (« Contenu du jeu gelé : liens expirés »), sans rien renvoyer ni réécrire. Rien pour une visite attendue (ses e-mails
# sont réémis), un e-mail « remplacé », un e-mail postérieur au recalage, ni sans recalage.
RSpec.describe "Envois : contenu du jeu gelé, liens expirés", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  def flags
    get "/app/admin/notifications", as: :json
    response.parsed_body["notifications"].to_h { |row| [ row["recipient"], row["frozen_links_expired"] == true ] }
  end

  it "signale seulement les e-mails du jeu gelé des visites parties" do
    with_tenant(acme) do
      site = create(:site, tenants: [ acme ])
      left = create(:visit, site: site, status: "left", scheduled_at: 2.hours.ago)
      expected = create(:visit, site: site, status: "expected", scheduled_at: 2.hours.from_now)
      create(:notification, visit: left, template: "visitor_mailer.invitation", recipient: "parti@visiteurs.example", status: "sent", created_at: 1.hour.ago)
      create(:notification, visit: left, template: "visitor_mailer.invitation", recipient: "remplace@visiteurs.example", status: "replaced", created_at: 1.hour.ago)
      create(:notification, visit: expected, template: "visitor_mailer.invitation", recipient: "attendu@visiteurs.example", status: "sent", created_at: 1.hour.ago)
    end
    sign_in("b.keller")
    expect(flags.values).to all(be(false)) # sans recalage : rien

    with_tenant(acme) do
      Seuil::Audit.record(DemoDateShift::ACTION, subject: acme, actor: DemoDateShift::ACTOR, after: { "from" => "x", "to" => "y", "days" => 1 })
      create(:notification, visit: Visit.find_by!(status: "left"), template: "visitor_mailer.cancelled", recipient: "suite@visiteurs.example",
                            status: "sent", created_at: 1.minute.from_now)
    end
    expect(flags).to eq("p•••@visiteurs.example" => true, "r•••@visiteurs.example" => false, "a•••@visiteurs.example" => false,
                        "s•••@visiteurs.example" => false)
  end
end
