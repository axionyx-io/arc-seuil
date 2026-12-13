# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : RGPD-04 (effacement), RGPD-02 (purge de conservation), NOT-07 et URG-07 (SMS ; revues sécurité
# du 13/11, MEDIUM-2 et MEDIUM e9d2f9b). L'effacement d'un visiteur d'une visite PARTAGÉE (groupe) retire aussi ses SMS
# (destinataire E.164), y compris un vrai SMS d'évacuation et sa ligne de liste figée ; la purge nocturne supprime les
# visites qui ont reçu un SMS d'évacuation sans échouer (clés étrangères).
RSpec.describe DataSubject, "#erase!", :roles do
  let(:acme) { create(:tenant, :acme) }
  let(:hall) { create(:site, name: "Hall", tenants: [ acme ]) }
  let(:security) { with_tenant(acme) { create(:user).tap { |u| create(:role_assignment, user: u, role: Role.built_in.find_by!(key: "security")) } } }

  # Visite de groupe : Ada et Charles présents ; une évacuation réelle leur envoie le SMS (liste figée, job exécuté).
  def group_with_evacuation_sms(at: Time.current)
    people = with_tenant(acme) do
      visit = create(:visit, site: hall, participants_count: 2, scheduled_at: at)
      [ [ "Lovelace", "079 123 45 67" ], [ "Babbage", "+41 79 765 43 21" ] ].map do |name, phone|
        visitor = create(:visitor, last_name: name, phone: phone)
        create(:visit_visitor, visit: visit, visitor: visitor)
        create(:check_in, visit: visit, site: hall, visitor: visitor, arrived_at: at)
        visitor
      end
    end
    context = AuthContext.new(security, acme)
    evacuation, = CrossTenant::Emergency.start!(hall, context, drill: false)
    CrossTenant::Emergency.send_sms!(evacuation, context)
    CrossTenant::Emergency.deliver_sms!(evacuation.id)
    CrossTenant::Emergency.end!(evacuation, context)
    people
  end

  # Revue dc94be0 (LOW) : le numéro de l'accord SMS donné par le lien est sur la participation ; l'effacement retrouve
  # aussi les SMS envoyés à ce numéro.
  it "retire les SMS envoyés au numéro donné par le lien de la visite (participation), pas seulement à celui du profil" do
    ada, charles = with_tenant(acme) do
      visit = create(:visit, site: hall, participants_count: 2)
      [ "Lovelace", "Babbage" ].map do |name|
        create(:visitor, last_name: name, phone: nil).tap { |v| create(:visit_visitor, visit: visit, visitor: v, sms_opt_in: true, sms_phone: "+41 79 111 22 #{name.size}#{name.size}") }
      end
    end
    with_tenant(acme) do
      [ ada, charles ].each do |v|
        vv = VisitVisitor.find_by!(visitor: v)
        Notification.create!(channel: "sms", recipient: Seuil::Adapters::Sms::PhoneNumber.e164(vv.sms_phone, default_country_code: "41"),
                             template: "sms.visit_reminder", locale: "fr", visit: vv.visit, status: "sent")
      end
      described_class.new(ada).erase!
    end
    expect(with_tenant(acme) { Notification.where(channel: "sms").map(&:recipient) }).to eq([ "+41791112277" ])
  end

  it "ne laisse ni SMS ni ligne de liste d'évacuation du visiteur effacé d'une visite de groupe" do
    ada, charles = group_with_evacuation_sms
    expect(with_tenant(acme) { Notification.where(channel: "sms", template: "sms.evacuation").count }).to eq(2)
    expect { with_tenant(acme) { described_class.new(ada).erase! } }.not_to raise_error
    recipients = with_tenant(acme) { Notification.where(channel: "sms").map(&:recipient) }
    expect(recipients).to eq([ "+41797654321" ])
    expect(ActsAsTenant.without_tenant { EvacuationSms.joins(:check_in).pluck("check_ins.visitor_id") }).to eq([ charles.id ])
  end

  it "laisse la purge nocturne supprimer une visite qui a reçu un SMS d'évacuation" do
    travel_to(400.days.ago) { group_with_evacuation_sms }
    purge = with_tenant(acme) { RetentionPurge.new.run! }
    expect(purge.counts["visits_deleted"]).to eq(1)
    expect(ActsAsTenant.without_tenant { EvacuationSms.count }).to eq(0)
  end
end
