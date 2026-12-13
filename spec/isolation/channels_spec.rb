# frozen_string_literal: true

require "rails_helper"

# Isolation des canaux temps réel (REC-02, URG-03 ; plan du lot 2 §4.5) : déclaration exhaustive, refus sans
# session, avec une session expirée ou d'un compte désactivé, et refus d'un enregistrement d'une autre entité.
RSpec.describe "Isolation — par le canal temps réel (SECU-04)", :roles, type: :channel do
  registry = YAML.safe_load_file(Rails.root.join("spec/isolation/channels.yml"), symbolize_names: true).fetch(:channels)

  let(:acme) { create(:tenant, :acme) }
  let(:globex) { create(:tenant, :globex) }
  let(:acme_site) { create(:site, name: "Acme — siège", tenants: [ acme ]) }
  let(:globex_site) { create(:site, name: "Globex — siège", tenants: [ globex ]) }
  let(:user) { create(:user, login: "reception.canal") }
  let(:session) { create(:session, user: user, tenant: acme, expires_at: 1.hour.from_now) }
  let(:records) { {} }

  before do
    Seuil::Permissions.install_built_in_roles!
    with_tenant(acme) { create(:role_assignment, user: user, role: Role.built_in.find_by!(key: "admin")) }
  end

  # Un enregistrement par modèle et par entité, réutilisé dans l'exemple (une seule évacuation ouverte par site).
  def record_for(entry, owner)
    records[[ entry[:model], owner ]] ||= case entry[:model]
    when "Site" then owner == :acme ? acme_site : globex_site
    when "Tenant" then owner == :acme ? acme : globex
    else
      tenant = owner == :acme ? acme : globex
      with_tenant(tenant) { create(entry[:model].underscore.to_sym, site: owner == :acme ? acme_site : globex_site) }
    end
  end

  def subscribe_to(entry, owner)
    stub_connection(current_session: session)
    channel_class = entry[:channel].constantize
    channel = channel_class.new(connection, "{}", { entry[:param] => record_for(entry, owner).public_id }.with_indifferent_access)
    channel.singleton_class.include(ActionCable::Channel::ChannelStub) # ce que fait `subscribe` d'un test de canal
    channel.subscribe_to_channel
    channel
  end

  it "déclare chaque canal de app/channels dans channels.yml" do
    Rails.application.eager_load!
    channels = ApplicationCable::Channel.descendants.map(&:name).sort
    expect(channels - registry.map { |e| e[:channel] }).to eq([])
    expect(registry.map { |e| e[:channel] } - channels).to eq([])
  end

  registry.each do |entry|
    describe entry[:channel] do
      it "accepte un enregistrement de l'entité de la session (contrôle positif)" do
        expect(subscribe_to(entry, :acme)).to be_confirmed
      end

      it "refuse l'enregistrement d'une autre entité et ne suit aucun de ses flux" do
        channel = subscribe_to(entry, :globex)
        expect(channel).to be_rejected
        expect(channel.send(:streams)).to be_empty
      end

      it "refuse une session expirée et un compte désactivé depuis l'ouverture du WebSocket" do
        session.update!(expires_at: 1.minute.ago)
        expect(subscribe_to(entry, :acme)).to be_rejected
        session.update!(expires_at: 1.hour.from_now)
        user.update!(active: false)
        expect(subscribe_to(entry, :acme)).to be_rejected
      end
    end
  end

  describe ApplicationCable::Connection, type: :channel do
    it "refuse la connexion sans session, avec une session expirée, d'un compte désactivé ou sans entité" do
      expect { connect "/cable" }.to have_rejected_connection
      token = Session.generate_token
      record = Session.create!(user: user, tenant: acme, token_digest: Session.digest_token(token), expires_at: 1.hour.from_now)
      cookies.signed[App::BaseController::SESSION_COOKIE] = token
      connect "/cable"
      expect(connection.current_session).to eq(record)
      record.update!(expires_at: 1.minute.ago)
      expect { connect "/cable" }.to have_rejected_connection
      record.update!(expires_at: 1.hour.from_now, tenant: nil)
      expect { connect "/cable" }.to have_rejected_connection
      record.update!(tenant: acme)
      user.update!(active: false)
      expect { connect "/cable" }.to have_rejected_connection
    end
  end
end
