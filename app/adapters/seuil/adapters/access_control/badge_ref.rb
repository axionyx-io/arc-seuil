# frozen_string_literal: true

module Seuil
  module Adapters
    module AccessControl
      # Badge émis (état « active » ou « revoked »).
      BadgeRef = Data.define(:external_ref, :access_profile, :issued_at, :status) do
        def active? = status == "active"
      end
    end
  end
end
