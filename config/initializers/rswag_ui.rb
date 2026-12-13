# frozen_string_literal: true

# Interface de consultation de l'API : /api/docs
Rswag::Ui.configure do |c|
  c.openapi_endpoint "/api-docs/v1/openapi.yaml", "Arc Seuil API v1"
end
