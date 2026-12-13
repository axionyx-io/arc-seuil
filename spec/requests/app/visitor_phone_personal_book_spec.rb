# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : VIS-10, ADR-0024, V2-9, décision d'Axionyx du 02/12 23h18 (2) précisée après la CI
# rouge de f40863a1 : le téléphone d'une fiche se modifie comme la fiche elle-même. Carnet partagé : réception et
# administrateur ; carnet PERSONNEL d'un hôte : son seul propriétaire (la réception le lit seulement, VIS-10). La réponse
# du carnet dit, ligne par ligne, si le téléphone est modifiable (can_edit_phone). Décision 02h43 : l'hôte PROPRIÉTAIRE
# modifie le téléphone de SON contact personnel (mêmes règles : retrait de l'accord durable, journal) ; un autre hôte : 404.
RSpec.describe "Téléphone d'une fiche du carnet personnel d'un hôte", :roles do
  let(:acme) { create(:tenant, :acme) }

  before { map_groups!(acme) }

  it "la réception ne peut ni voir de bouton ni modifier le téléphone d'un contact personnel d'hôte ; elle peut sur le carnet partagé" do
    favre = sign_in("d.favre")
    personal, shared = with_tenant(acme) do
      [ create(:visitor, first_name: "Paul", last_name: "Perso", owner_user: favre, phone: "+41790000000"),
        create(:visitor, first_name: "Sam", last_name: "Partage", phone: nil) ]
    end
    sign_in("a.martin")
    get "/app/visitors", as: :json
    rows = response.parsed_body["visitors"].index_by { |v| v["public_id"] }
    expect([ rows[personal.public_id]["can_edit_phone"], rows[shared.public_id]["can_edit_phone"] ]).to eq([ false, true ])
    patch "/app/visitors/#{personal.public_id}", params: { visitor: { phone: "079 765 43 21" } }, as: :json
    # Décision 02h58 : la réception VOIT la fiche (lecture du carnet), son refus est donc 403 ; un 404 mentirait.
    expect(response).to have_http_status(:forbidden)
    expect(with_tenant(acme) { personal.reload.phone }).to eq("+41790000000")
    with_tenant(acme) { expect(AuditEvent.where(action: "visitor_book.phone_changed")).to be_empty }
    patch "/app/visitors/#{shared.public_id}", params: { visitor: { phone: "079 765 43 21" } }, as: :json
    expect(response).to have_http_status(:ok)
  end

  it "l'hôte propriétaire modifie le téléphone de SON contact (accord retiré, journalisé) ; un autre hôte : 404" do
    favre = sign_in("d.favre")
    personal = with_tenant(acme) do
      create(:visitor, first_name: "Contact", last_name: "Privé", owner_user: favre, phone: "+41790000000", sms_consent_at: 1.day.ago)
    end
    get "/app/visitors", as: :json
    expect(response.parsed_body["visitors"].find { |v| v["public_id"] == personal.public_id }["can_edit_phone"]).to be(true)
    patch "/app/visitors/#{personal.public_id}", params: { visitor: { phone: "079 765 43 21" } }, as: :json
    expect(response).to have_http_status(:ok)
    expect(with_tenant(acme) { personal.reload.then { |v| [ v.phone, v.sms_consent_at ] } }).to eq([ "+41797654321", nil ])
    with_tenant(acme) do
      expect(AuditEvent.where(action: %w[visitor_book.phone_changed visit.sms_consent]).order(:id).pluck(:action))
        .to eq(%w[visitor_book.phone_changed visit.sms_consent])
    end
    sign_in("b.keller") # autre hôte (administrateur et hôte) : il ne VOIT pas le carnet personnel de d.favre → 404 (02h58)
    patch "/app/visitors/#{personal.public_id}", params: { visitor: { phone: "079 111 11 11" } }, as: :json
    expect(response).to have_http_status(:not_found)
    expect(with_tenant(acme) { personal.reload.phone }).to eq("+41797654321")
  end
end
