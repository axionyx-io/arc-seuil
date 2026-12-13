# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-06 (exports programmés envoyés par e-mail) : le job envoie le mois passé le 1er (ou en
# rattrapage) et une seule fois par période ; jamais à un destinataire inactif ou qui n'a plus stats.read ; chaque
# entité sous sa propre portée ; une génération = un événement export.created ; une remise échouée est renvoyée ; un
# export en panne n'arrête pas les suivants.
RSpec.describe ScheduledExportsJob, :roles, type: :request do # connexions de l'annuaire factice pour créer les comptes
  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }

  before do
    create(:site, name: "Acme — siège", tenants: [ acme ])
    create(:site, name: "Globex — dépôt", tenants: [ globex ])
    map_groups!(acme)
    %w[b.keller d.favre].each { |login| sign_in(login) && delete("/app/session") }
  end

  def user(login) = User.find_by!(login: login)

  def sent(tenant) = with_tenant(tenant) { Notification.where(template: "admin_mailer.scheduled_export").order(:id).to_a }

  def generations(tenant) = CrossTenant::AuditTrail.events_for(tenant).select { |e| e.action == "export.created" && e.after_data["scheduled"] }

  it "envoie le mois passé le 1er, une seule fois, et le rattrape plus tard dans le mois s'il n'est pas parti" do
    export = with_tenant(acme) { create(:scheduled_export, user: user("b.keller"), frequency: "monthly") }
    first = Date.current.beginning_of_month
    described_class.perform_now(today: first + 9) # rattrapage : le job n'a pas tourné le 1er
    described_class.perform_now(today: first + 10)
    expect(sent(acme).map(&:recipient)).to eq([ user("b.keller").email ])
    expect(export.reload.last_period_to).to eq(first - 1)
    expect(generations(acme).sole.after_data).to include("scheduled" => "monthly", "from" => (first - 1).beginning_of_month.iso8601,
                                                         "to" => (first - 1).iso8601)
    described_class.perform_now(today: first.next_month)
    expect(sent(acme).size).to eq(2)
  end

  it "n'envoie rien à un destinataire sans stats.read ni à un compte désactivé" do
    with_tenant(acme) do
      create(:scheduled_export, user: user("d.favre")) # hôte : pas d'accès aux statistiques
      create(:scheduled_export, user: user("b.keller"))
    end
    user("b.keller").update!(active: false)
    described_class.perform_now(today: Date.current.beginning_of_week)
    expect(sent(acme)).to be_empty
    expect(generations(acme)).to be_empty
  end

  it "traite chaque entité sous sa propre portée : le lien et l'e-mail restent dans l'entité de l'export" do
    with_tenant(acme) { create(:scheduled_export, user: user("b.keller")) }
    described_class.perform_now(today: Date.current.beginning_of_week)
    expect(sent(acme).size).to eq(1)
    expect(sent(globex)).to be_empty
    expect(generations(globex)).to be_empty
  end

  it "renvoie la période dont l'e-mail a définitivement échoué, et seulement celle-là (revue 35)" do
    export = with_tenant(acme) { create(:scheduled_export, user: user("b.keller")) }
    monday = Date.current.beginning_of_week
    described_class.perform_now(today: monday)
    with_tenant(acme) { export.reload.last_notification.update!(status: "failed") }
    described_class.perform_now(today: monday + 1) # même période : renvoyée, l'e-mail n'est jamais arrivé
    described_class.perform_now(today: monday + 2) # remise en file : plus rien
    expect(sent(acme).size).to eq(2)
    expect(with_tenant(acme) { export.reload.last_notification }).to eq(sent(acme).last)
  end

  it "n'envoie pas plus de 3 fois la même période à une adresse qui rebondit" do
    export = with_tenant(acme) { create(:scheduled_export, user: user("b.keller")) }
    monday = Date.current.beginning_of_week
    5.times do |day|
      described_class.perform_now(today: monday + day)
      with_tenant(acme) { export.reload.last_notification.update!(status: "bounced") }
    end
    expect(sent(acme).size).to eq(ScheduledExport::ATTEMPTS_MAX)
    described_class.perform_now(today: monday + 7) # période suivante : de nouveau due
    expect(sent(acme).size).to eq(ScheduledExport::ATTEMPTS_MAX + 1)
  end

  it "un export en panne n'empêche pas les suivants de partir (revue 36)" do
    broken, healthy = with_tenant(acme) do
      [ create(:scheduled_export, user: user("b.keller"), frequency: "monthly"), create(:scheduled_export, user: user("b.keller")) ]
    end
    allow(Notifier).to receive(:email).and_wrap_original do |original, **args|
      raise ActiveRecord::StatementInvalid, "panne" if args.dig(:params, :scheduled_export) == broken

      original.call(**args)
    end
    expect { described_class.perform_now(today: Date.current.beginning_of_month.next_month) }.not_to raise_error
    expect(sent(acme).size).to eq(1)
    expect(with_tenant(acme) { [ broken.reload.last_period_to, healthy.reload.last_period_to.present? ] }).to eq([ nil, true ])
  end
end
