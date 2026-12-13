# frozen_string_literal: true

module Journey
  # Étapes connues et faits du contexte. Une nouvelle étape (badge, message, Wi-Fi…) s'ajoute ici, avec son écran au
  # kiosque ; le validateur et l'éditeur lisent ce catalogue, jamais une liste en dur.
  module Steps
    CATALOG = {
      "identity" => { required: true },
      "host" => { required: true },
      "form" => {},
      "policy" => {},
      "tasks" => {},
      "safety" => {},
      "photo" => {},
      "summary" => { required: true }
    }.freeze
    REQUIRED = CATALOG.select { |_, step| step[:required] }.keys.freeze
    FIRST = "identity"
    LAST = "summary"
    # Les réponses du formulaire ne sont connues qu'après l'étape « form » : un aiguillage sur une réponse vient après.
    ANSWERS_FROM = "form"

    # Faits connus dès le début du parcours, avec le type de leur valeur.
    FACTS = {
      "announced" => :boolean, # visiteur attendu (QR ou e-mail d'un rendez-vous)
      "returning" => :boolean, # « Je suis déjà venu »
      "photo_enabled" => :boolean, # photo activée pour l'entité
      "locale" => :locale, # langue choisie à la tablette
      # Un document à signer du type a changé ou sa signature a expiré pour ce visiteur (KIO-05, Q3 ; calculé par le
      # serveur, PolicySigning.pending, E4). Vrai : l'évaluateur remet l'étape « policy » si le chemin l'évite (Path).
      "policy_due" => :boolean
    }.freeze
  end
end
