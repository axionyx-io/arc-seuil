# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : ADM-15 (copier les paramètres d'un site vers un autre ; modèles de parcours réutilisables).
RSpec.describe "Back-office : copie des réglages d'un site et modèles de parcours (ADM-15)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:geneve) { create(:site, name: "Acme — Genève", tenants: [ acme ]) }
  let(:lausanne) { create(:site, name: "Acme — Lausanne", tenants: [ acme ]) }
  let(:globex_site) { create(:site, name: "Globex — siège", tenants: [ globex ]) }

  before do
    map_groups!(acme)
    geneve.site_tenant_for(acme).update_settings!("texts" => { "welcome" => { "fr" => "Bienvenue à Genève" } }, "colors" => { "primary" => "#123456" },
                                                  "default_site" => true, "shared_registry" => true, "expected_only" => true)
    geneve.site_tenant_for(acme).logo.attach(io: StringIO.new(fake_png), filename: "logo.png", content_type: "image/png")
    sign_in("b.keller")
  end

  def copy(groups, apply: false, target: lausanne)
    post "/app/admin/sites/#{geneve.public_id}/copy_settings", params: { target: target.public_id, groups: groups, apply: apply }, as: :json
  end

  it "montre ce qui changera sans rien écrire, puis copie les groupes choisis seulement, journalisé" do
    copy(%w[texts colors theme])
    expect(response.parsed_body).to include("applied" => false)
    expect(response.parsed_body["changes"].keys).to contain_exactly("texts", "colors", "logo")
    expect(lausanne.site_tenant_for(acme).reload.site_settings.texts).to eq({})

    copy(%w[texts colors theme], apply: true)
    target = lausanne.site_tenant_for(acme).reload
    expect(target.site_settings.text("welcome", :fr)).to eq("Bienvenue à Genève")
    expect(target.site_settings.to_h).to include("colors" => { "primary" => "#123456" }, "expected_only" => false,
                                                  "default_site" => false, "shared_registry" => false)
    expect(target.logo.blob.id).not_to eq(geneve.site_tenant_for(acme).logo.blob.id) # nouveau fichier, jamais partagé
    event = with_tenant(acme) { AuditEvent.where(action: "site_tenant.updated").last }
    expect(event.after_data).to include("copied_from" => geneve.public_id, "fields" => contain_exactly("texts", "colors", "logo"))

    copy(%w[texts], apply: true)
    expect(response.parsed_body["changes"]).to eq({}) # déjà identiques
  end

  # Revue de code e7-m1 (V2 point 15) : la mise en forme des textes (texts_doc) est copiée AVEC les textes, et une mise en
  # forme seule différente est un changement des textes : montrée et journalisée sous « texts », jamais « texts_doc »
  # (le Journal et l'écran de copie n'ont de libellé que pour le groupe).
  def rich(text, bold)
    { "fr" => { "type" => "doc", "content" => [ { "type" => "paragraph", "content" => [
      { "type" => "text", "text" => text }, { "type" => "text", "text" => bold, "marks" => [ { "type" => "bold" } ] }
    ] } ] } }
  end

  def rich_texts!(site_tenant, doc)
    site_tenant.update_settings!(site_tenant.site_settings.rich_text_changes({ "welcome" => doc }))
  end

  it "copie texts ET texts_doc ensemble ; mise en forme seule différente → changement sous « texts », journalisé ainsi", :aggregate_failures do
    source = geneve.site_tenant_for(acme)
    target = lausanne.site_tenant_for(acme)
    rich_texts!(source, rich("Bienvenue ", "à Genève"))
    copy(%w[texts], apply: true)
    target.reload
    expect(target.site_settings.to_h["texts_doc"]).to eq("welcome" => rich("Bienvenue ", "à Genève"))
    expect(target.site_settings.to_h.dig("texts", "welcome")).to eq("fr" => "Bienvenue à Genève")

    # Même texte brut, mise en forme différente (gras ailleurs) : la copie le voit et le dit sous « texts ».
    rich_texts!(source, rich("Bienvenue à ", "Genève"))
    expect(source.reload.site_settings.to_h.dig("texts", "welcome")).to eq(target.site_settings.to_h.dig("texts", "welcome"))
    copy(%w[texts])
    expect(response.parsed_body["changes"].keys).to eq([ "texts" ])
    expect(response.body).not_to include("texts_doc")
    copy(%w[texts], apply: true)
    expect(target.reload.site_settings.to_h["texts_doc"]).to eq("welcome" => rich("Bienvenue à ", "Genève"))
    event = with_tenant(acme) { AuditEvent.where(action: "site_tenant.updated").last }
    expect(event.after_data["fields"]).to eq([ "texts" ])
  end

  it "refuse un site d'une autre entité, le même site ou un groupe inconnu" do
    copy(%w[texts], target: globex_site)
    expect(response).to have_http_status(:not_found)
    copy(%w[texts], target: geneve)
    expect(response).to have_http_status(:unprocessable_content)
    copy(%w[wifi_passphrase default_site])
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "duplique un type complet en modèle de parcours : parcours, règles, champs, tâches, consignes et vidéo" do
    source = with_tenant(acme) do
      VisitorType.install_defaults!.find { |t| t.key == "contractor" }.tap do |type|
        create(:form_field, visitor_type: type, key: "accompagne", kind: "boolean")
        type.reload.update!(flow: %w[identity host form policy tasks safety summary], safety_text_i18n: { "fr" => "Casque." },
                            flow_rules: [ { "skip" => "safety", "field" => "accompagne", "equals" => true } ])
        type.safety_video.attach(io: StringIO.new("\x00\x00\x00\x18ftypisom".b + ("\x00".b * 20)), filename: "c.mp4", content_type: "video/mp4")
        # V2-14 : le parcours (règles comprises) vit dans le brouillon de parcours, que la duplication copie.
        JourneyVersion.draft_for(type).save_draft!(Journey::Legacy.from(type.reload))
      end
    end
    post "/app/admin/visitor_types/#{source.public_id}/duplicate", params: { key: "electricien", name_i18n: { fr: "Électricien" } }, as: :json
    expect(response).to have_http_status(:created), response.body
    with_tenant(acme) do
      copy = VisitorType.find_by!(key: "electricien")
      expect([ copy.task_templates, copy.safety_text_i18n ]).to eq([ source.task_templates, source.safety_text_i18n ])
      expect(JourneyVersion.draft_for(copy).document).to eq(JourneyVersion.draft_for(source).document) # parcours et règles
      expect(JourneyVersion.draft_for(copy).document["nodes"].count { |node| node["kind"] == "branch" }).to eq(1)
      expect(copy.form_fields.map(&:key)).to eq(source.form_fields.map(&:key))
      expect(copy.safety_video.blob.id).not_to eq(source.safety_video.blob.id)
      expect(AuditEvent.where(action: "visitor_type.created").last.after_data).to include("key" => "electricien", "from" => "contractor")
    end
    post "/app/admin/visitor_types/#{source.public_id}/duplicate", params: { key: "electricien", name_i18n: { fr: "Doublon" } }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "réserve copie et duplication à l'administrateur" do
    type = with_tenant(acme) { VisitorType.install_defaults!.first }
    delete "/app/session"
    sign_in("a.martin")
    copy(%w[texts], apply: true)
    expect(response.status).to be_in([ 403, 404 ])
    post "/app/admin/visitor_types/#{type.public_id}/duplicate", params: { key: "copie", name_i18n: { fr: "Copie" } }, as: :json
    expect(response.status).to be_in([ 403, 404 ])
    expect(lausanne.site_tenant_for(acme).reload.site_settings.texts).to eq({})
  end

  it "applique un modèle à un type existant : aperçu sans écriture, application journalisée, jamais d'une autre entité", :aggregate_failures do
    source, target = with_tenant(acme) do
      types = VisitorType.install_defaults!
      [ types.find { |t| t.key == "contractor" }.tap { |t| t.update!(questionnaire: true) }, types.find { |t| t.key == "visitor" } ]
    end
    foreign = with_tenant(globex) { create(:visitor_type, key: "pirate") }
    sign_in("b.keller")
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: source.public_id }, as: :json
    expect(response.parsed_body).to include("applied" => false)
    expect(response.parsed_body.dig("changes", "settings")).to include("questionnaire") # parcours : changes.journey (V2-14)
    expect(with_tenant(acme) { target.reload.questionnaire }).to be(false)

    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: source.public_id, apply: true }, as: :json
    expect(response.parsed_body).to include("applied" => true)
    expect(with_tenant(acme) { [ target.reload.questionnaire, target.key ] }).to eq([ true, "visitor" ])
    expect(with_tenant(acme) { JourneyVersion.draft_for(target).document }).to eq(with_tenant(acme) { JourneyVersion.draft_for(source).document })
    expect(with_tenant(acme) { AuditEvent.where(action: "visitor_type.updated").last.after_data }).to include("template" => source.public_id)

    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: foreign.public_id, apply: true }, as: :json
    expect(response).to have_http_status(:not_found)
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: target.public_id }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: {}, as: :json
    expect(response).to have_http_status(:unprocessable_content) # modèle requis
    delete "/app/session"
    sign_in("a.martin")
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: source.public_id, apply: true }, as: :json
    expect(response.status).to be_in([ 403, 404 ])
  end

  it "copie l'heure du départ automatique vers un bâtiment que l'entité gère, jamais vers celui d'une autre (plan l.101)" do
    geneve.update!(auto_checkout_at: "18:30")
    lausanne.update!(auto_checkout_at: "20:00")
    copy(%w[departure], apply: true)
    expect(response.parsed_body).to include("applied" => true)
    expect(lausanne.reload.auto_checkout_at.strftime("%H:%M")).to eq("18:30")

    hall = create(:site, name: "Hall commun", tenants: [ globex, acme ])
    hall.site_tenant_for(globex).update!(primary: true)
    hall.update!(auto_checkout_at: "21:00")
    copy(%w[departure], apply: true, target: hall)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to include("error" => "building_not_managed") # refus nommé, dit à l'écran
    expect(hall.reload.auto_checkout_at.strftime("%H:%M")).to eq("21:00")
  end

  # Revue ceccddb (LOW) : un champ de même clé mais d'un autre type dans le modèle est refusé, et le refus dit pourquoi.
  it "refuse d'appliquer un modèle dont un champ de même clé a un autre type, refus nommé", :aggregate_failures do
    source, target = with_tenant(acme) do
      types = VisitorType.install_defaults!
      [ types.find { |t| t.key == "contractor" }, types.find { |t| t.key == "visitor" } ].tap do |(from, to)|
        create(:form_field, visitor_type: from, key: "vehicule", kind: "list",
                            options: [ { "value" => "camion", "label_i18n" => { "fr" => "Camion" } } ], label_i18n: { "fr" => "V" })
        create(:form_field, visitor_type: to, key: "vehicule", kind: "text", label_i18n: { "fr" => "V" })
      end
    end
    sign_in("b.keller")
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: source.public_id }, as: :json
    expect(response.parsed_body.dig("changes", "kind_conflicts")).to eq([ "vehicule" ])
    post "/app/admin/visitor_types/#{target.public_id}/apply_template", params: { template: source.public_id, apply: true }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.parsed_body).to include("error" => "kind_conflict")
    expect(response.parsed_body["details"].first).to include("vehicule")
    expect(with_tenant(acme) { target.form_fields.find_by!(key: "vehicule").kind }).to eq("text")
  end
end
