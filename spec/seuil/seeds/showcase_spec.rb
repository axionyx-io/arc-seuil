# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/seeds/showcase").to_s

# Exigences couvertes : STA-01, STA-02, REC-01, URG-01 (données d'une instance de présentation : historique pour les
# statistiques, présents pour le registre et la liste d'urgence). Jeu fictif, idempotent, sans autre e-mail que l'avis du
# colis ; la
# journée avance avec l'heure sans toucher une visite traitée à la main. Lot 4 (démo du 17/11) : URG-05, OPT-01, VIS-16,
# SECU-08, SEC-04 (visiteuse présente pour la liste d'urgence, colis avec photo, visite à approuver, compte de secours
# verrouillable, liste partagée active des deux côtés). V2-10 (Axionyx 02/12, décision Q8) : aucun nom en écriture arabe dans
# le jeu de démonstration, ni dans ses fichiers ni en base après pose.
RSpec.describe Seuil::Seeds::Showcase do
  let(:zone) { ActiveSupport::TimeZone["Europe/Zurich"] }
  # INT-09 : fournisseur de démonstration, domaine et groupe, posés seulement si l'instance a le secret du client ET son
  # fournisseur (émetteur et domaine en variables d'environnement, jamais en dur : dépôt public, point 19).
  let(:sso_env) do
    { "SEUIL_DEMO_SSO_CLIENT_SECRET" => "secret-de-demo", "SEUIL_DEMO_SSO_ISSUER" => "https://idp.example/realms/seuil-demo",
      "SEUIL_DEMO_SSO_DOMAIN" => "votre-entreprise.example" }
  end

  def seed!(install: false) = expect { described_class.new.run(install:) }.to output(/Démo : 2 entités, 3 sites, 3 kiosques, 11 utilisateurs/).to_stdout
  def demo = Tenant.find_by!(slug: "demo")
  def snapshot = with_tenant(demo) { [ Visit.count, CheckIn.count, Visitor.count, WatchlistEntry.count, DailyStat.count ] }

  it "prépare 90 jours d'historique en semaine, sans doublon ni nouvel envoi au second passage" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      seed!
      first = snapshot
      seed!
      expect(snapshot).to eq(first)
      with_tenant(demo) do
        days = Visit.where(scheduled_at: ...zone.today.beginning_of_day).pluck(:scheduled_at).map { |t| t.in_time_zone(zone).to_date }
        expect([ days.min >= zone.today - 90, days.uniq.none? { |d| d.saturday? || d.sunday? } ]).to eq([ true, true ])
        expect([ Visit.where(status: "left").count, DailyStat.sum(:arrivals) ]).to all(be > 200)
      end
      # Seul envoi du jeu : l'avis du colis (NOT-05), UN message, assistant en copie (V2-11, Axionyx
      # 02/12, décisions Q9/E4 d'Axionyx).
      expect(Tenant.order(:slug).map { |t| with_tenant(t) { Notification.pluck(:template).tally } })
        .to eq([ { "parcel_mailer.parcel_received" => 1 }, {} ])
    end
  end

  it "n'utilise que des sociétés et adresses fictives, et montre une journée en cours" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      seed!
      expect(Tenant.pluck(:name)).to contain_exactly("Votre entreprise", "Entité partenaire")
      expect(User.pluck(:email)).to all(match(/@(votre-entreprise|demo-partenaire)\.example\z/))
      expect(Site.all.to_h { |site| [ site.name, site.assembly_point_list.size ] }).to eq("Siège" => 2, "Atelier" => 1, "Hall partagé" => 1) # appel jouable (URG-03)
      with_tenant(demo) do
        expect(Visitor.pluck(:email)).to all(end_with("@visiteurs.example"))
        expect(WatchlistEntry.pluck(:kind)).to contain_exactly("banned", "vip")
        # À 11 h : des présents sur le siège, aucune sortie dans le futur.
        expect(Visit.where(scheduled_at: zone.today.all_day, status: "arrived").count).to be >= 4
        expect(CheckIn.where("left_at > ?", Time.current).count).to eq(0)
      end
    end
  end

  it "fait avancer la journée à chaque passage sans modifier une visite traitée à la main" do
    travel_to(zone.local(2026, 11, 12, 8, 0)) { seed! }
    handled = with_tenant(demo) do
      visit = Visit.find_by!(scheduled_at: zone.local(2026, 11, 12, 13, 30))
      visit.update!(status: "cancelled", cancelled_at: Time.current) # la personne qui présente annule ce rendez-vous
      visit
    end
    expected_before = with_tenant(demo) { Visit.where(scheduled_at: zone.local(2026, 11, 12, 10, 0)).pick(:status) }
    travel_to(zone.local(2026, 11, 12, 15, 0)) { seed! }
    with_tenant(demo) do
      expect(expected_before).to eq("expected")
      expect(Visit.where(scheduled_at: zone.local(2026, 11, 12, 10, 0)).pick(:status)).to eq("arrived")
      expect(Visit.where(scheduled_at: zone.local(2026, 11, 12, 9, 30)).pick(:status)).to eq("left")
      expect(Visit.where(scheduled_at: zone.local(2026, 11, 12, 11, 0)).pick(:status)).to eq("expected") # créneau « attendu »
      expect(handled.reload.status).to eq("cancelled")
    end
  end

  # Revue du 12/11 : taux de pré-annonce et de signature crédibles (T13) ; siège équipé, Wi-Fi du jour et badges (T18) ;
  # compte de secours gardé avec son rôle ; points de rassemblement modifiés en démonstration non écrasés.
  it "donne des taux crédibles, équipe le siège et garde les réglages faits pendant une démonstration" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      rescue_user = create(:user, :local, login: "demo.secours", password: "mot-de-passe-de-secours-123")
      expect { described_class.new.run }.to output(/Démo : 2 entités, 3 sites, 3 kiosques, 12 utilisateurs/).to_stdout
      siege = Site.find_by!(name: "Siège")
      with_tenant(demo) do
        rates = Statistics.report(zone.today - 30, zone.today - 1)[:rates]
        expect(rates[:preannounce]).to be_between(0.7, 0.9)
        expect(rates[:signature]).to be_between(0.8, 0.98)
        expect(Signature.count).to be > 50
        expect(Signature.joins(:image_attachment).count).to eq(Signature.count)
        settings = siege.site_tenant_for(demo)
        expect([ settings.site_settings.wifi_enabled, settings.site_settings.access_control,
                 Seuil::Adapters::Wifi::DailyPassphrase.new(site_tenant: settings).current? ]).to eq([ true, true, true ])
        expect(RoleAssignment.where(user: rescue_user).map { |assignment| assignment.role.key }).to eq([ "admin" ])
      end
    end
  end

  it "ne réécrit pas les points de rassemblement modifiés pendant une démonstration" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      seed!
      siege = Site.find_by!(name: "Siège")
      siege.update!(assembly_points: [ { "key" => "parvis", "name_i18n" => { "fr" => "Parvis" } } ])
      seed!
      expect(siege.reload.assembly_point_list.map { |point| point["key"] }).to eq([ "parvis" ])
    end
  end

  # ADM-06 (audit neutre du 26/11, ROUGE) : les textes d'accueil et de fin posés par l'administrateur revenaient à leur
  # valeur d'origine à xx:05, heure du passage horaire (`demo.sh showcase`). Le passage suivant ne réécrit plus aucun
  # réglage déjà posé : textes du site, couleurs et confidentialité de l'entité, Wi-Fi, badges, approbation, partage.
  it "garde les textes de la borne et les réglages changés pendant une démonstration au passage horaire suivant" do
    travel_to(zone.local(2026, 11, 12, 15, 0)) { seed! }
    siege = Site.find_by!(name: "Siège")
    hall = Site.find_by!(name: "Hall partagé")
    texts = { "welcome" => { "fr" => "Bonjour AUDIT", "de" => "Hallo AUDIT", "en" => "Hello AUDIT" },
              "farewell" => { "fr" => "Au revoir AUDIT", "de" => "Tschüss AUDIT", "en" => "Bye AUDIT" } }
    with_tenant(demo) do
      siege.site_tenant_for(demo).update_settings!(texts: texts, wifi_enabled: false, access_control: false)
      hall.site_tenant_for(demo).update_settings!(shared_watchlist: false)
      VisitorType.find_by!(key: "sensitive_contractor").update!(requires_approval: false)
    end
    demo.update!(colors: { "primary" => "#123456", "accent" => "#654321" }, privacy_text: { "fr" => "Texte AUDIT" })

    travel_to(zone.local(2026, 11, 12, 16, 5)) { seed! } # passage horaire de 16h05

    with_tenant(demo) do
      settings = siege.reload.site_tenant_for(demo).site_settings
      expect(settings.texts).to eq(texts)
      expect([ settings.wifi_enabled, settings.access_control ]).to eq([ false, false ])
      expect(hall.reload.site_tenant_for(demo).site_settings.shared_watchlist).to be(false)
      expect(VisitorType.find_by!(key: "sensitive_contractor").requires_approval).to be(false)
    end
    expect(demo.reload.colors).to eq("primary" => "#123456", "accent" => "#654321")
    expect(demo.privacy_text).to eq("fr" => "Texte AUDIT")
  end

  # Audit neutre du 26/11 : à 06:43, le registre du jour montrait déjà une visiteuse « arrivée à 08:00 ».
  it "n'inscrit jamais une arrivée dans le futur, même au passage de l'aube" do
    travel_to(zone.local(2026, 11, 27, 6, 43)) do
      seed!
      expect(ActsAsTenant.without_tenant { CheckIn.where("arrived_at > ?", Time.current).count }).to eq(0)
    end
  end

  # INT-09 : la preuve DNS du domaine de connexion unique dépend de l'identifiant public de
  # l'entité ; les entités fictives gardent le même identifiant après chaque remise à neuf (base recréée).
  it "donne aux entités fictives un identifiant public stable d'une remise à neuf à l'autre" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    first = Tenant.order(:slug).pluck(:slug, :public_id)
    expect(first.to_h["demo"]).to eq(described_class.stable_public_id("demo"))
    expect(first.map(&:last)).to all(match(HasPublicId::UUID_FORMAT))
    DatabaseCleaner.clean_with(:truncation) if defined?(DatabaseCleaner)
    ActsAsTenant.without_tenant { [ RoleAssignment, GroupRoleMapping ].each(&:delete_all) }
    expect(described_class.stable_public_id("demo")).to eq(first.to_h["demo"]) # même valeur, calculée
  end

  it "ne pose aucun fournisseur sans émetteur ni domaine, même avec le secret" do
    %w[SEUIL_DEMO_SSO_ISSUER SEUIL_DEMO_SSO_DOMAIN].each do |missing|
      stub_const("ENV", ENV.to_h.merge(sso_env).except(missing))
      travel_to(zone.local(2026, 11, 12, 11, 0)) { seed!(install: true) }
      expect(with_tenant(demo) { SsoProvider.count }).to eq(0), missing
    end
  end

  it "pose le fournisseur OIDC de démonstration, son domaine et le groupe des hôtes quand le secret est réglé" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      seed!
      expect(with_tenant(demo) { SsoProvider.count }).to eq(0) # sans secret : rien
      stub_const("ENV", ENV.to_h.merge(sso_env))
      allow_any_instance_of(SsoDomain).to receive(:dns_proof?).and_return(true) # rubocop:disable RSpec/AnyInstance
      seed!(install: true) # remise à neuf suivante (le passage horaire ne pose plus aucun réglage : décision du 28/11)
    end
    with_tenant(demo) do
      provider = SsoProvider.sole
      expect([ provider.issuer, provider.client_id, provider.enabled, provider.protocol ])
        .to eq([ "https://idp.example/realms/seuil-demo", "seuil-demo", true, "oidc" ])
      expect(provider.domains.sole).to have_attributes(domain: "votre-entreprise.example", verified_by: "dns")
      expect(GroupRoleMapping.find_by!(group_dn: "oidc:seuil-demo-hotes").role.key).to eq("host")
    end
  end

  # INT-04 (audit neutre du 26/11) : l'entité partenaire sur le contrôleur Wi-Fi simulé, « Votre entreprise » sur la phrase du jour.
  it "met l'entité partenaire sur le contrôleur Wi-Fi simulé, une seule fois" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) { seed! }
    partner = Tenant.find_by!(slug: "demo-partenaire")
    expect([ partner.settings.dig("adapters", "wifi"), demo.settings.to_h.dig("adapters", "wifi") ]).to eq([ "fake", nil ])
    partner.update!(settings: { "adapters" => { "wifi" => "daily_passphrase" } }) # choix fait pendant une démonstration
    travel_to(zone.local(2026, 11, 12, 12, 5)) { seed! }
    expect(partner.reload.settings.dig("adapters", "wifi")).to eq("daily_passphrase")
  end

  # REC-08 (revue du 12/11) : le départ automatique se montre dès le matin, réglage visible et départs d'hier soir.
  it "règle le départ automatique au siège et laisse deux départs automatiques d'hier soir, une seule fois" do
    travel_to(zone.local(2026, 11, 12, 11, 0)) do
      seed!
      seed!
      siege = Site.find_by!(name: "Siège")
      expect(siege.auto_checkout_at.strftime("%H:%M")).to eq("19:00")
      with_tenant(demo) do
        auto = CheckIn.where(site: siege, departure_origin: "auto")
        expect(auto.pluck(:left_at).map { |t| t.in_time_zone(zone).strftime("%d/%m %H:%M") }).to eq([ "11/11 19:00" ] * 2)
        expect(auto.map { |check_in| check_in.visit.status }.uniq).to eq([ "left" ])
      end
    end
  end

  # V2-10 (Axionyx 02/12 : « on a pu voir un nom en arabe … ça ne sert à rien. C'était juste pour le site de démo ») : ni les
  # fichiers du jeu ni les fiches posées n'ont de caractère d'écriture arabe ; l'écriture de droite à gauche reste prise en
  # charge par les PDF, prouvée sur des données de test (spec/services/roster_pdf_rtl_spec.rb, pdf_fonts_spec.rb).
  it "ne contient aucun nom en écriture arabe, ni dans les fichiers du jeu ni en base après pose (V2-10)", :aggregate_failures do
    arabic = /\p{Arabic}/
    files = Dir[Rails.root.join("db/seeds/**/*").to_s].select { |f| File.file?(f) }
    expect(files.select { |f| File.binread(f).force_encoding(Encoding::UTF_8).scrub.match?(arabic) }.map { |f| File.basename(f) }).to eq([])
    travel_to(zone.local(2026, 11, 17, 9, 0)) do
      seed!
      names = ActsAsTenant.without_tenant { Visitor.all.map { |v| [ v.first_name, v.last_name, v.company ].join(" ") } }
      expect(names).not_to be_empty
      expect(names.grep(arabic)).to eq([])
    end
  end

  it "pose les données du lot 4 une seule fois, sans autre e-mail que l'avis du colis, et les garde au passage suivant", :aggregate_failures do
    travel_to(zone.local(2026, 11, 17, 9, 0)) do
      seed!
      seed!
      partner = Tenant.find_by!(slug: "demo-partenaire")
      hall = Site.find_by!(name: "Hall partagé")
      with_tenant(demo) do
        present = Visitor.match_in(Visitor.shared, "last_name" => "Rochat-Brügger", "first_name" => "Maëlle", "email" => "maelle.rochat-brugger@visiteurs.example")
        expect([ present.first_name, present.last_name ]).to eq(%w[Maëlle Rochat-Brügger]) # nom accentué gardé tel quel (P2)
        expect(CheckIn.where(visitor: present, left_at: nil).count).to eq(1) # présente aujourd'hui, une fois
        parcel = Parcel.where(status: "awaiting").sole
        expect(parcel.label_photo.download).to start_with("\xFF\xD8".b) # JPEG
        expect(Visit.where(status: "pending_approval").count).to eq(1)
        expect(VisitApproval.approvers(Visit.find_by!(status: "pending_approval")).map(&:login)).to include("demo.admin")
        expect(hall.site_tenant_for(demo).site_settings.shared_watchlist).to be(true)
      end
      with_tenant(partner) do
        expect(WatchlistEntry.pluck(:kind)).to eq([ "banned" ])
        expect(hall.site_tenant_for(partner).site_settings.shared_watchlist).to be(true)
      end
      lockable = User.find_by!(login: "demo.verrou")
      expect([ lockable.local?, lockable.otp_enabled?, lockable.locked? ]).to eq([ true, true, false ])
      expect(CrossTenant::Authentication.roles_for(lockable, demo).pluck(:key)).to eq([ "reception" ])
      # Seul envoi du jeu : l'avis du colis (NOT-05), UN message, assistant en copie (V2-11, Axionyx
      # 02/12, décisions Q9/E4 d'Axionyx).
      expect(Tenant.order(:slug).map { |t| with_tenant(t) { Notification.pluck(:template).tally } })
        .to eq([ { "parcel_mailer.parcel_received" => 1 }, {} ])
    end
  end

  # Rapport de la démo du 16/11 : demo.verrou portait le nom du compte de secours d'Axionyx ; nom distinct, rétabli sur un
  # compte gardé par la remise à neuf.
  it "donne au compte à verrouiller un nom distinct de celui du compte de secours d'Axionyx, même déjà créé" do
    travel_to(zone.local(2026, 11, 17, 9, 0)) do
      seed!
      lockable = User.find_by!(login: "demo.verrou")
      expect(lockable.name).to eq("Compte à verrouiller (démonstration)")
      lockable.update_columns(name: "Compte de secours (démonstration)") # rubocop:disable Rails/SkipsModelValidations
      seed!(install: true) # compte local gardé par la remise à neuf, qui réinstalle tout
      expect(lockable.reload.name).to eq("Compte à verrouiller (démonstration)")
    end
  end

  # STA-06 (simulation démo, consigne d'Axionyx du 27/11) : un export programmé prêt pour « Envoyer maintenant », une fois.
  it "pose un export programmé hebdomadaire pour l'administrateur, une seule fois" do
    travel_to(zone.local(2026, 11, 17, 9, 0)) do
      seed!
      seed!
      exports = with_tenant(demo) { ScheduledExport.all.map { |e| [ e.user.login, e.frequency, e.site_id ] } }
      expect(exports).to eq([ [ "demo.admin", "weekly", nil ] ])
    end
  end
end
