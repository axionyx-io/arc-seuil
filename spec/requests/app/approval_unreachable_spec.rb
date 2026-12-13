# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-16 (approbation d'une visite par un responsable avant l'envoi de l'invitation).
# (ordre d'Axionyx du 28/11, lot C) : si AUCUN approbateur n'a d'adresse e-mail, personne n'est
# prévenu, et ce n'était dit que dans docs/administration.md. L'écran le dit au moment de choisir le type (nouvelle
# visite, type de visiteur) et d'enregistrer ; la barre du haut des approbateurs compte les visites à approuver.
RSpec.describe "Approbation sans approbateur joignable (VIS-16)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let!(:site) { create(:site, name: "Acme — siège", time_zone: "Europe/Zurich", tenants: [ acme ]) }
  let!(:type) { with_tenant(acme) { VisitorType.install_defaults!.first.tap { |t| t.update!(requires_approval: true) } } }

  before do
    map_groups!(acme)
    %w[b.keller d.favre a.martin].each { |login| sign_in(login) && delete("/app/session") }
  end

  def user(login) = User.find_by!(login: login)
  def context = JSON.parse(Nokogiri::HTML5(response.body).at_css("#app")["data-context"])
  def without_addresses!(*logins) = logins.each { |login| user(login).update_columns(email: nil) } # rubocop:disable Rails/SkipsModelValidations

  def book!
    post "/app/visits", params: { visit: { site: site.public_id, visitor_type: type.public_id, scheduled_at: 3.days.from_now.strftime("%Y-%m-%d 10:00") },
                                  visitors: [ { first_name: "Marie", last_name: "Curie", email: "marie@radium.example" } ] }, as: :json
  end

  # Tous les approbateurs de la visite de d.favre (responsable et détenteurs de visits.approve), sans l'hôte lui-même.
  def approvers = with_tenant(acme) { VisitApproval.approvers(Visit.new(host_user: user("d.favre"), created_by: user("d.favre"))) }

  it "aucun approbateur n'a d'adresse : le demandeur le lit au choix du type et à l'enregistrement, l'approbateur voit 1 dans la barre" do
    without_addresses!(*approvers.map(&:login))
    sign_in("d.favre")
    get "/app/visits/new", as: :json
    expect(response.parsed_body["visitor_types"].find { |t| t["public_id"] == type.public_id }).to include("requires_approval" => true)
    expect(response.parsed_body).to include("approvers_reachable" => false)
    book!
    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include("approval_pending" => true, "approval_unreachable" => true,
                                            "approval_notice" => I18n.t("app.visits.approval_unreachable", locale: :fr))
    delete "/app/session"

    sign_in("b.keller")
    get "/app"
    expect(context).to include("approvals_pending" => 1)
  end

  it "un approbateur joignable : aucune phrase, la barre compte quand même la visite en attente" do
    sign_in("d.favre")
    get "/app/visits/new", as: :json
    expect(response.parsed_body).to include("approvers_reachable" => true)
    book!
    expect(response.parsed_body).to include("approval_pending" => true, "approval_unreachable" => false)
    expect(response.parsed_body).not_to have_key("approval_notice")
    delete "/app/session"
    sign_in("b.keller")
    get "/app"
    expect(context).to include("approvals_pending" => 1)
    sign_in("d.favre")
    get "/app"
    expect(context).to include("approvals_pending" => 0) # jamais sa propre demande
  end

  it "type de visiteur à approuver : l'administrateur apprend que personne avec le droit d'approuver n'a d'adresse" do
    sign_in("b.keller")
    get "/app/admin/visitor_types/#{type.public_id}", as: :json
    expect(response.parsed_body).to include("approvers_reachable" => true)
    holders = with_tenant(acme) do
      RoleAssignment.joins(:role).where("JSON_CONTAINS(roles.permissions, ?)", Seuil::Permissions::VISITS_APPROVE.to_json).pluck(:user_id)
    end
    User.where(id: holders).find_each { |holder| holder.update_columns(email: nil) } # rubocop:disable Rails/SkipsModelValidations
    get "/app/admin/visitor_types/#{type.public_id}", as: :json
    expect(response.parsed_body).to include("approvers_reachable" => false)
  end
end
