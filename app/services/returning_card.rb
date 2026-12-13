# frozen_string_literal: true

# Fiche du contact montrée à la borne au « Je suis déjà venu·e » (point 2 de la fiche V2, à la place de « C'est bien
# vous ? »), calculée par le SERVEUR :
# - seulement les champs standard visibles dans au moins un type de visiteur de l'entité (FormField non masqué) ;
# - civilité, prénom, nom, entreprise, fonction : en clair, modifiables ;
# - e-mail et téléphone : JAMAIS la valeur, seulement une indication masquée (« m•••@•••.ch », « •••• 53 ») ; le
#   champ reste vide, à ressaisir pour le changer ;
# - rien d'autre : ni pièce, plaque, notes, photo, documents, hôte, historique, ni champ personnalisé.
# La borne n'écrit jamais la fiche : ce qui est modifié part avec la visite et devient une proposition à l'accueil.
module ReturningCard
  CLEAR_KEYS = %w[salutation first_name last_name company job_title].freeze
  MASKED_KEYS = %w[email phone].freeze

  module_function

  # Clés montrées : champs standard visibles dans au moins un type de l'entité, prénom et nom toujours.
  def keys
    visible = FormField.standard.visible.distinct.pluck(:key)
    FormField::STANDARD_KEYS.select { |key| visible.include?(key) || %w[first_name last_name].include?(key) }
  end

  def for(visitor)
    fields = keys.map do |key|
      label = FormField::STANDARD.dig(key, :label_i18n, I18n.locale.to_s) || FormField::STANDARD.dig(key, :label_i18n, "fr")
      if CLEAR_KEYS.include?(key)
        { key: key, label: label, value: visitor[key].presence }
      else
        { key: key, label: label, value: nil, hint: masked(key, visitor[key]) }
      end
    end
    { fields: fields }
  end

  def masked(key, value)
    value = value.to_s.strip
    return nil if value.empty?

    key == "email" ? masked_email(value) : "•••• #{value.gsub(/\D/, '').last(2)}"
  end

  # « m•••@•••.ch » : première lettre et domaine de premier niveau seulement.
  def masked_email(email)
    local, domain = email.split("@", 2)
    tld = domain.to_s.split(".").last
    "#{local.to_s.first}•••@•••#{".#{tld}" if tld.present? && domain.include?('.')}"
  end
end
