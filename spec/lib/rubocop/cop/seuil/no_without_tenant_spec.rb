# frozen_string_literal: true

require "spec_helper"
require "rubocop"
require "rubocop/rspec/support"
require_relative "../../../../../lib/rubocop/cop/seuil/no_without_tenant"

# Point 7 du plan §6 : le cop interdit ActsAsTenant.without_tenant hors des modules autorisés.
RSpec.describe RuboCop::Cop::Seuil::NoWithoutTenant, :config do
  include RuboCop::RSpec::ExpectOffense

  let(:config) { RuboCop::Config.new({}, "/app/.rubocop.yml") }

  it "signale un appel dans un contrôleur" do
    expect_offense(<<~RUBY, "/app/app/controllers/app/visits_controller.rb")
      ActsAsTenant.without_tenant { Visit.count }
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^ ActsAsTenant.without_tenant est réservé aux modules CrossTenant::* et KioskApp::SiteScope (SECU-04). Passez par eux, ou ajoutez le fichier à la liste blanche avec relecture humaine.
    RUBY
  end

  it "accepte l'appel dans CrossTenant::* et KioskApp::SiteScope" do
    expect_no_offenses("ActsAsTenant.without_tenant { Visit.count }", "/app/app/models/cross_tenant/site_registry.rb")
    expect_no_offenses("::ActsAsTenant.without_tenant { Visit.count }", "/app/app/controllers/kiosk_app/site_scope.rb")
  end
end
