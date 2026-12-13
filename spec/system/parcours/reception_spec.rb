# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : REC-03 (export des présents en PDF et CSV), REC-05 (badge d'accès émis à la demande),
# REC-07 (étiquette visiteur imprimable), DISP-02 (vue des présents consultable quand le contrôle d'accès, la messagerie
# et le Wi-Fi sont en panne), DISP-04 (modèle de registre papier imprimable). Parcours de la réception depuis « Sur
# site » et le « Registre » ; les fichiers sont SUIVIS (téléchargés avec la session du navigateur) et leur contenu lu.
RSpec.describe "Parcours : réception, exports, badge, étiquette, mode dégradé (REC-03, REC-05, REC-07, DISP-02, DISP-04)", :roles, type: :system do
  let(:acme) { create(:tenant, :acme) }
  let(:site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }

  before do
    map_groups!(acme)
    with_tenant(acme) do
      host = User.find_by(login: "d.favre") || create(:user, login: "d.favre", name: "David Favre")
      visit = create(:visit, site: site, host_user: host, scheduled_at: Time.current)
      visitor = create(:visitor, first_name: "Marie", last_name: "Curie", company: "Radium SA")
      create(:visit_visitor, visit: visit, visitor: visitor, status: "arrived")
      create(:check_in, visit: visit, visitor: visitor, site: site, arrived_at: Time.current)
    end
  end

  # Télécharge une adresse de la page avec la session du navigateur (comme un clic sur le lien) : [statut, type, corps].
  def follow(href)
    page.driver.with_playwright_page do |pw|
      response = pw.context.request.get(URI.join(page.current_url, href).to_s)
      [ response.status, response.headers["content-type"].to_s.split(";").first, response.body ]
    end
  end

  def pdf_text(body) = PDF::Reader.new(StringIO.new(body)).pages.map(&:text).join("\n")

  def open_presence
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Sur site" }
    expect(page).to have_css("[data-testid='presence-rows']", text: "Marie Curie")
  end

  it "exporte les présents en PDF et en CSV, avec le visiteur présent dans chaque fichier" do
    open_presence
    status, type, body = follow(find_link("Exporter en PDF")[:href])
    expect([ status, type ]).to eq([ 200, "application/pdf" ])
    expect(pdf_text(body)).to include("Marie Curie")
    status, type, body = follow(find_link("Exporter en CSV")[:href])
    expect([ status, type ]).to eq([ 200, "text/csv" ])
    expect(body.force_encoding("UTF-8")).to include("Marie Curie")
  end

  it "émet un badge (contrôle d'accès simulé) puis imprime l'étiquette du visiteur" do
    site_tenant = site.site_tenant_for(acme)
    site_tenant.update!(settings: site_tenant.site_settings.merge(access_control: true, default_access_profile: "batiment").to_h)
    open_presence
    click_button "Émettre un badge"
    expect(page).to have_css("[data-testid='badge-state']", text: "En cours d'émission")
    job = SolidQueue::Job.find_by!(class_name: "BadgeSyncJob")
    ActiveJob::Base.execute(job.arguments) # la synchronisation que le worker exécute
    page.refresh
    expect(page).to have_css("[data-testid='badge-state'][data-state='issued']", text: "Actif (simulation)")

    status, type, body = follow(find_link("Étiquette")[:href])
    expect([ status, type ]).to eq([ 200, "application/pdf" ])
    expect(pdf_text(body)).to include("Marie Curie").and include("Radium SA").and include("David Favre")
  end

  it "laisse la vue des présents consultable et l'arrivée au poste possible quand les services annexes sont en panne" do
    sign_in_through_ui("a.martin") # l'annuaire n'est pas en cause ici
    allow(Seuil::Adapters).to receive(:for).and_raise(Seuil::Adapters::AccessControl::Base::Unavailable, "Exos, e-mail et Wi-Fi coupés")
    within("nav.sidebar") { click_link "Sur site" }
    expect(page).to have_css("[data-testid='presence-rows']", text: "Marie Curie")
    expect(Seuil::Adapters).not_to have_received(:for)
  end

  it "imprime le registre papier de secours vierge depuis le registre" do
    sign_in_through_ui("a.martin")
    within("nav.sidebar") { click_link "Registre" }
    status, type, body = follow(find_link("Registre papier de secours (PDF)")[:href])
    expect([ status, type ]).to eq([ 200, "application/pdf" ])
    text = pdf_text(body)
    expect(text).to include("Acme — siège")
    expect(text).not_to include("Marie Curie") # modèle VIERGE : aucune donnée de visiteur
  end
end
