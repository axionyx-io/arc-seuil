# frozen_string_literal: true

module Seuil
  # Version sémantique du produit : source unique, égale à la dernière version publiée de CHANGELOG.md (vérifié par
  # spec/requests/api/v1/ping_spec.rb) ; rendue par GET /api/v1/ping (« 0.1.0 » annoncé).
  VERSION = "1.0.0-rc.1"
end
