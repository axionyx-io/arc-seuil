# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : URG-07 (SMS d'évacuation aux visiteurs présents), NOT-04 (texte fixe sans nom), NOT-07 (indicatifs
# permis). Revue du 13/11 : liste figée sous le verrou du site puis envoi en job hors verrou ; réserve propre à
# l'évacuation, hors plafonds des SMS ordinaires ; prévenue seulement quand tout est parti, renvoi des non-envoyés ;
# exercice : seuls les visiteurs qui ont choisi le SMS. Accueil commun : toutes les entités du site (Q-L2-2), chaque SMS
# sous la portée et par la passerelle de l'entité du visiteur.
RSpec.describe "SMS d'évacuation (URG-07)", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:hall) { create(:site, name: "Hall commun", tenants: [ acme, globex ]) }

  def present!(tenant, last_name, phone, sms: false)
    with_tenant(tenant) do
      visit = create(:visit, site: hall)
      visitor = create(:visitor, last_name: last_name, phone: phone)
      create(:visit_visitor, visit: visit, visitor: visitor, sms_opt_in: sms)
      create(:check_in, visit: visit, site: hall, visitor: visitor)
    end
  end

  def start!(drill:)
    post "/app/evacuations", params: { site: hall.public_id, drill: drill }, as: :json
    response.parsed_body.dig("evacuation", "public_id")
  end

  def sms_rows(tenant) = with_tenant(tenant) { Notification.where(channel: "sms").to_a }
  def run_job = SolidQueue::Job.where(class_name: "EvacuationSmsJob", finished_at: nil).each { |j| ActiveJob::Base.execute(j.arguments) && j.update!(finished_at: Time.current) }
  def evacuation(id) = ActsAsTenant.without_tenant { Evacuation.find_by!(public_id: id) }

  before do
    map_groups!(acme)
    map_groups!(globex)
    present!(acme, "Curie", "079 123 45 67", sms: true)
    present!(acme, "SansNumero", nil)
    present!(globex, "Meitner", "+49 30 1234567")
    present!(globex, "Surtaxe", "+882 1234 5678")
    with_tenant(acme) do
      create(:check_in, visit: create(:visit, site: hall), site: hall, visitor: create(:visitor, phone: "+41790000099"),
                        arrived_at: 2.hours.ago, left_at: 1.hour.ago)
    end
  end

  it "fige la liste sans rien envoyer sous le verrou, puis le job envoie un SMS par présent joignable, toutes entités" do
    sign_in("c.rossi")
    id = start!(drill: false)
    allow(Notifier).to receive(:sms).and_call_original
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response).to have_http_status(:ok), response.body
    expect(response.parsed_body).to include("queued" => 2, "without_phone" => 2)
    expect(Notifier).not_to have_received(:sms) # rien d'envoyé pendant la requête (verrou du site)
    expect(response.parsed_body.dig("evacuation", "sms")).to eq("pending" => 2)
    allow(CrossTenant::Emergency).to receive(:with_site_lock).and_call_original
    run_job
    expect(CrossTenant::Emergency).not_to have_received(:with_site_lock) # l'envoi ne bloque jamais l'appel nominal
    # Chacun sous la portée de son entité ; jamais le numéro surtaxé (+882).
    expect([ sms_rows(acme), sms_rows(globex) ].map { |rows| rows.map(&:recipient) }).to eq([ [ "+41791234567" ], [ "+49301234567" ] ])
    expect(evacuation(id)).to have_attributes(sms_count: 2, sms_sent_at: be_present)
    expect(Seuil::Adapters::Sms::Fake.deliveries.size).to eq(2)
  end

  it "ne renvoie jamais à qui l'a reçu ; renvoie aux seuls non-envoyés, et prévient seulement quand tout est parti" do
    sign_in("c.rossi")
    id = start!(drill: false)
    allow(Seuil::Adapters::Sms::Fake).to receive(:new).and_wrap_original do |original, **kw|
      original.call(**kw).tap { |fake| allow(fake).to receive(:send_sms).and_raise(Seuil::Adapters::Sms::Base::Unavailable) }
    end
    post "/app/evacuations/#{id}/sms", as: :json
    run_job
    expect([ evacuation(id).sms_sent_at, ActsAsTenant.without_tenant { EvacuationSms.pluck(:status) } ]).to eq([ nil, %w[failed failed] ])
    allow(Seuil::Adapters::Sms::Fake).to receive(:new).and_call_original
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body["queued"]).to eq(2)
    run_job
    expect(evacuation(id).sms_sent_at).to be_present
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response).to have_http_status(:conflict)
    expect(Seuil::Adapters::Sms::Fake.deliveries.size).to eq(2)
    audit = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "evacuation.sms_sent" } # la demande (la remise : sms_delivered)
    expect(audit.map { |e| e.after_data["queued"] }).to eq([ 2, 2 ])
    expect(audit.map(&:after).join).not_to include("Curie", "79123")
    expect(CrossTenant::AuditTrail.events_for(acme).map(&:action)).to include("cross_tenant.read")
  end

  # Revues du 13/11 (Axionyx, Axionyx) : les rappels de toutes les entités ont épuisé le plafond de la
  # plateforme ; l'alarme réelle part quand même vers tous les présents.
  # G5 d'Axionyx (22h25) : un job tué pendant l'envoi laisse une ligne « sending » ; elle ne bloque pas le renvoi.
  it "renvoie après un job interrompu : une ligne figée en cours d'envoi depuis plus de 2 minutes repart" do
    sign_in("c.rossi")
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    ActsAsTenant.without_tenant { EvacuationSms.order(:id).first.update!(status: "sending") } # job tué au milieu
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response).to have_http_status(:conflict) # encore récent : peut-être en cours
    travel(CrossTenant::Emergency::STALE_AFTER + 1.second) do
      post "/app/evacuations/#{id}/sms", as: :json
      expect(response.parsed_body["queued"]).to eq(2)
      run_job
      expect(Seuil::Adapters::Sms::Fake.deliveries.size).to eq(2)
      expect(evacuation(id).sms_sent_at).to be_present
    end
  end

  # G5 d'Axionyx (22h26) : passerelle en panne, délai court et coupe-circuit ; file dédiée prioritaire.
  it "coupe après 3 indisponibilités d'affilée : les restants passent en échec, renvoyables, sans attendre chacun" do
    6.times { |i| present!(acme, "Groupe#{i}", "+41 79 000 10 #{10 + i}") }
    sign_in("c.rossi")
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    calls = 0
    allow(Seuil::Adapters::Sms::Fake).to receive(:new).and_wrap_original do |original, **kw|
      expect(kw).to include(timeout: Notifier::EVACUATION_SMS_TIMEOUT) # délai court pour l'alerte
      original.call(**kw).tap do |fake|
        allow(fake).to receive(:send_sms) do
          calls += 1
          raise Seuil::Adapters::Sms::Base::Unavailable
        end
      end
    end
    run_job
    statuses = ActsAsTenant.without_tenant { EvacuationSms.where(tenant_id: acme.id).pluck(:status) }
    expect([ calls, statuses.uniq ]).to eq([ 4, [ "failed" ] ]) # 3 essais chez Acme (le reste coupé) et 1 chez Globex
    expect(EvacuationSmsJob.new.queue_name).to eq("critical")
  end

  # G5 d'Axionyx (23h48) : une longue liste encore en cours n'est jamais déclarée perdue tant qu'elle avance.
  it "refuse le renvoi tant que la liste avance, même avec des lignes en attente anciennes ; l'accepte une fois immobile" do
    sign_in("c.rossi")
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    first, second = ActsAsTenant.without_tenant { EvacuationSms.order(:id).to_a }
    ActsAsTenant.without_tenant do
      second.update_columns(updated_at: 3.minutes.ago) # rubocop:disable Rails/SkipsModelValidations
      first.update_columns(status: "sent", updated_at: 30.seconds.ago) # rubocop:disable Rails/SkipsModelValidations
    end
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response).to have_http_status(:conflict) # en cours : une ligne a bougé il y a 30 s
    expect(ActsAsTenant.without_tenant { second.reload.status }).to eq("pending")
    ActsAsTenant.without_tenant { first.update_columns(updated_at: 3.minutes.ago) } # rubocop:disable Rails/SkipsModelValidations
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body["queued"]).to eq(1) # seule la ligne non partie repart
  end

  it "n'est jamais affamé par les SMS ordinaires : plafond de la plateforme épuisé par des rappels, l'alerte part quand même" do
    allow(SmsCredits).to receive(:platform_limit).and_return(2)
    allow(SmsDeliveryJob).to receive(:perform_later)
    [ acme, globex ].each do |tenant|
      with_tenant(tenant) { Notifier.sms(template: "sms.visit_reminder", to: "+41790000001", locale: "fr", visit: nil, params: {}) }
    end
    expect { with_tenant(acme) { Notifier.sms(template: "sms.visit_reminder", to: "+41790000002", locale: "fr", visit: nil, params: {}) } }
      .to raise_error(Notifier::QuotaReached) # plafond de la plateforme atteint
    sign_in("c.rossi")
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    run_job
    expect(Seuil::Adapters::Sms::Fake.deliveries.map { |m| m[:to] }).to contain_exactly("+41791234567", "+49301234567")
    expect(evacuation(id).sms_sent_at).to be_present
    expect { with_tenant(acme) { Notifier.sms(template: "sms.evacuation", to: "+41791234567", locale: "fr", visit: nil, params: {}) } }
      .to raise_error(ArgumentError) # l'alerte ne part que de sa liste figée
  end

  it "écrit l'alerte dans la langue de l'invitation du visiteur, sinon dans celle de son entité" do
    hahn = present!(globex, "Hahn", "+49 30 7654321")
    with_tenant(globex) do
      Notification.create!(channel: "email", template: "visitor_mailer.invitation", recipient: hahn.visitor.email, locale: "de",
                           visit: hahn.visit, status: "sent")
    end
    sign_in("c.rossi")
    id = start!(drill: false)
    post "/app/evacuations/#{id}/sms", as: :json
    run_job
    bodies = Seuil::Adapters::Sms::Fake.deliveries.to_h { |m| [ m[:to], m[:body] ] }
    expect(bodies["+49307654321"]).to start_with("EVAKUIERUNG")
    expect(bodies["+41791234567"]).to start_with("ÉVACUATION")
  end

  it "pendant un exercice : rien sans choix explicite ; avec le choix, aux seuls visiteurs qui ont choisi le SMS" do
    sign_in("c.rossi")
    id = start!(drill: true)
    post "/app/evacuations/#{id}/sms", as: :json
    expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "drill" ])
    post "/app/evacuations/#{id}/sms", params: { drill_confirmed: true }, as: :json
    expect(response.parsed_body["queued"]).to eq(1)
    run_job
    expect(Seuil::Adapters::Sms::Fake.deliveries.map { |m| m[:to] }).to eq([ "+41791234567" ])
  end

  # URG-07, §7.5 (tour du CDC du 28/11, lot B) : compteurs qui ne couvraient pas tout le monde (9 présents, « destinataires :
  # 1 ; sans numéro : 0 ») ; les présents sans accord SMS (exercice) et ceux déjà prévenus (renvoi) sont comptés, sans nom.
  it "rend un compte qui couvre chaque présent : destinataires, sans accord SMS (exercice), sans numéro, déjà prévenus" do
    sign_in("c.rossi")
    id = start!(drill: true)
    post "/app/evacuations/#{id}/sms", params: { drill_confirmed: true }, as: :json
    expect(response.parsed_body).to include("queued" => 1, "without_consent" => 3, "without_phone" => 0, "already_sent" => 0)
    run_job
    present!(acme, "Tardif", "079 765 43 21", sms: true)
    post "/app/evacuations/#{id}/sms", params: { drill_confirmed: true }, as: :json
    expect(response.parsed_body).to include("queued" => 1, "without_consent" => 3, "without_phone" => 0, "already_sent" => 1)
    real = start_real_after_drill!(id)
    post "/app/evacuations/#{real}/sms", as: :json
    expect(response.parsed_body).to include("queued" => 3, "without_consent" => 0, "without_phone" => 2, "already_sent" => 0)
    audit = CrossTenant::AuditTrail.events_for(acme).select { |e| e.action == "evacuation.sms_sent" }.last
    expect(audit.after_data).to include("without_consent" => 0, "already_sent" => 0)
    expect(response.body).not_to include("Curie", "Tardif")
  end

  def start_real_after_drill!(drill_id)
    patch "/app/evacuations/#{drill_id}/end", as: :json
    start!(drill: false)
  end

  it "refuse l'hôte, une évacuation terminée, et l'évacuation d'un site que l'entité ne dessert pas" do
    sign_in("c.rossi")
    id = start!(drill: false)
    delete "/app/session"
    sign_in("d.favre")
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response).to have_http_status(:not_found) # comme la fin d'évacuation : introuvable sans evacuation.manage
    delete "/app/session"
    sign_in("c.rossi")
    patch "/app/evacuations/#{id}/end", as: :json
    post "/app/evacuations/#{id}/sms", as: :json
    expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "ended" ])
    other = create(:site, tenants: [ globex ])
    other_evacuation = with_tenant(globex) { create(:evacuation, site: other, started_at: Time.current) }
    post "/app/evacuations/#{other_evacuation.public_id}/sms", as: :json
    expect(response).to have_http_status(:not_found)
    expect(ActsAsTenant.without_tenant { EvacuationSms.count }).to eq(0)
  end

  # G5 Axionyx du 14/11 09h26 (LOW bloquant de la revue 11f025d) : passerelle non reliée → refus d'emblée, rien n'est
  # figé, l'écran ne propose pas l'envoi.
  it "refuse l'envoi quand la passerelle SMS n'est pas reliée, sans figer de liste, et le dit à l'écran d'urgence" do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("none")
    sign_in("c.rossi")
    id = start!(drill: false)
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["sms_available"]).to be(false)
    post "/app/evacuations/#{id}/sms", as: :json
    expect([ response.status, response.parsed_body["error"] ]).to eq([ 422, "unavailable" ])
    expect(ActsAsTenant.without_tenant { EvacuationSms.count }).to eq(0)
    expect(sms_rows(acme) + sms_rows(globex)).to be_empty
  end

  # Revue 09f29c2 (LOW) : accueil commun, passerelle reliée chez Globex seulement ; l'écran d'Acme propose l'envoi, seuls
  # les visiteurs de Globex sont figés, ceux d'Acme comptés « sans numéro » ; rien n'est envoyé par la passerelle d'Acme.
  it "sur un accueil commun, propose l'envoi si une entité a sa passerelle, et ne fige que les visiteurs de ces entités" do
    with_tenant(acme) { acme.update!(settings: acme.settings.to_h.merge("adapters" => { "sms" => "none" })) }
    sign_in("c.rossi")
    id = start!(drill: false)
    get "/app/emergency", params: { site: hall.public_id }, as: :json
    expect(response.parsed_body["sms_available"]).to be(true)
    post "/app/evacuations/#{id}/sms", as: :json
    expect(response.parsed_body).to include("queued" => 1, "without_phone" => 3)
    run_job
    expect([ sms_rows(acme), sms_rows(globex) ].map { |rows| rows.map(&:recipient) }).to eq([ [], [ "+49301234567" ] ])
  end

  # G5 Axionyx du 14/11 12h21 : accueil commun, Globex reliée, Acme sans passerelle. Repli de la plateforme disponible
  # (passerelle réelle de l'installation) : le visiteur d'Acme reçoit l'alerte par elle ; sans repli : « sans numéro ».
  it "accueil commun, entité sans passerelle : alerte par la passerelle de la plateforme si le repli est disponible, sinon sans numéro" do
    with_tenant(acme) { acme.update!(settings: acme.settings.to_h.merge("adapters" => { "sms" => "none" })) }
    platform = Seuil::Adapters::Sms::Fake.new
    allow(Seuil::Adapters).to receive(:for).and_call_original
    allow(Seuil::Adapters).to receive(:for).with(:sms, timeout: anything).and_return(platform) # passerelle de la plateforme
    sign_in("c.rossi")
    [ [ false, 1, 3, [] ], [ true, 2, 2, [ "+41791234567" ] ] ].each do |fallback, queued, without, acme_sent|
      allow(CrossTenant::Emergency).to receive(:platform_sms_fallback?).and_return(fallback)
      ActsAsTenant.without_tenant { EvacuationSms.delete_all && Evacuation.where(ended_at: nil).update_all(ended_at: Time.current) } # rubocop:disable Rails/SkipsModelValidations
      id = start!(drill: false)
      post "/app/evacuations/#{id}/sms", as: :json
      expect(response.parsed_body).to include("queued" => queued, "without_phone" => without), "repli #{fallback}"
      run_job
      expect(with_tenant(acme) { Notification.where(channel: "sms", template: "sms.evacuation", status: %w[sent delivered]).pluck(:recipient) }).to eq(acme_sent)
    end
    expect(with_tenant(acme) { AuditEvent.where(action: "notification.sent").last.after_data }).to include("account" => "platform_fallback")
  end

  it "ne déclare le repli de la plateforme disponible qu'avec une passerelle réelle de l'installation" do
    allow(Seuil.config).to receive(:dig).and_call_original
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("fake")
    expect(CrossTenant::Emergency.platform_sms_fallback?).to be(false)
    allow(Seuil.config).to receive(:dig).with(:adapters, :sms).and_return("gateway")
    allow(Seuil::Adapters).to receive(:deliverable?).with(:sms).and_return(true)
    expect(CrossTenant::Emergency.platform_sms_fallback?).to be(true)
  end
end
