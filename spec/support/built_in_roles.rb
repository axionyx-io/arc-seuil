# frozen_string_literal: true

# Les rôles intégrés sont (ré)installés avant les exemples qui en ont besoin (metadata :roles).
RSpec.configure do |config|
  config.before(:each, :roles) do
    Seuil::Permissions.install_built_in_roles!
  end
end
