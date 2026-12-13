# frozen_string_literal: true

require "seuil/demo"
require "seuil/production_secrets"
require "seuil/version"
require "seuil/permissions"
require "seuil/audit"
require "seuil/features"
require "seuil/extensions"

module Seuil
  # Configuration produit (config/seuil.yml), accessible partout via Seuil.config.
  def self.config
    @config ||= Rails.application.config_for(:seuil)
  end

  def self.reset_config!
    @config = nil
  end
end
