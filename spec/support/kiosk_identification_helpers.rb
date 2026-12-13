# frozen_string_literal: true

# Identification au kiosque en deux temps (V2-2, V2-3 ; décision d'Axionyx de 22h00) pour les specs de requête : l'adresse
# rend des candidats (référence scellée et « Marie C. »), la confirmation de l'un d'eux rend salutation, jeton et faits.
module KioskIdentificationHelpers
  # Rend la réponse de confirmation du candidat `label` (le seul, par défaut) ; nil si l'adresse ne donne rien.
  def identify_and_confirm(path, email, tenant:, label: nil, locale: "fr")
    post "/kiosk/#{path}", params: { tenant: tenant.public_id, email: email, locale: locale }
    return nil unless response.successful?

    candidates = response.parsed_body["candidates"]
    candidate = label ? candidates.find { |c| c["label"] == label } : candidates.sole
    post "/kiosk/identification/confirm", params: { tenant: tenant.public_id, ref: candidate["ref"], locale: locale }
    response.parsed_body
  end
end

RSpec.configure { |config| config.include KioskIdentificationHelpers, type: :request }
