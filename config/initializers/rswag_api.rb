# frozen_string_literal: true

# Sert la description OpenAPI générée par les specs (rswag) : /api-docs/v1/openapi.yaml (ADR-0020).
Rswag::Api.configure do |c|
  c.openapi_root = Rails.root.join("swagger").to_s
end
