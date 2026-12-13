# frozen_string_literal: true

# Fabriques des modèles métier (étape 5). Les modèles scopés prennent l'entité courante par défaut ;
# un site est rattaché à cette entité à la demande.
FactoryBot.define do
  factory :visitor_type do
    tenant { ActsAsTenant.current_tenant }
    sequence(:key) { |n| "type_#{n}" }
    name_i18n { { "fr" => "Visiteur", "de" => "Besucher", "en" => "Visitor" } }
    flow { VisitorType::DEFAULT_FLOW }

    trait :contractor do
      key { "contractor" }
      name_i18n { { "fr" => "Intervenant", "de" => "Handwerker", "en" => "Contractor" } }
      access_profile { "contractor" }
    end

    trait :group do
      key { "group" }
      flow { %w[identity host form summary] }
      send_wifi { false }
      send_policy { false }
    end
  end

  factory :form_field do
    tenant { ActsAsTenant.current_tenant }
    visitor_type
    sequence(:key) { |n| "field_#{n}" }
    label_i18n { { "fr" => "Champ", "de" => "Feld", "en" => "Field" } }
    kind { "text" }
    requirement { "optional" }
  end

  factory :visitor do
    tenant { ActsAsTenant.current_tenant }
    sequence(:first_name) { |n| "Prénom#{n}" }
    sequence(:last_name) { |n| "Nom#{n}" }
    company { "Société fictive" }
    sequence(:email) { |n| "visiteur#{n}@exemple.example" }
    phone { "+41 00 000 00 00" }
  end

  # Jeton de recherche par début de mot (VIS-10) : normalement créé par Visitor (after_save).
  factory :visitor_search_token do
    tenant { ActsAsTenant.current_tenant }
    visitor
    token { "fic" }
  end

  factory :visit do
    tenant { ActsAsTenant.current_tenant }
    site { create(:site, tenants: [ ActsAsTenant.current_tenant ]) }
    host_user factory: :user
    visitor_type
    scheduled_at { 1.day.from_now.change(hour: 10) }
    duration_min { 60 }
    purpose { "Réunion" }
    status { "expected" }
  end

  factory :visit_visitor do
    tenant { ActsAsTenant.current_tenant }
    visit
    visitor
  end

  # Version du parcours (V2 point 14) : brouillon par défaut ; :frozen pour une version figée.
  factory :journey_version do
    tenant { ActsAsTenant.current_tenant }
    visitor_type
    document { Journey::Legacy.document_for(visitor_type.flow, []) }

    trait :frozen do
      sequence(:number) { |n| n }
      frozen_at { Time.current }
    end
  end

  factory :check_in do
    tenant { ActsAsTenant.current_tenant }
    visit
    visitor
    site { visit.site }
    arrived_at { Time.current }
    origin { "kiosk" }
  end

  factory :badge do
    tenant { ActsAsTenant.current_tenant }
    check_in
    access_profile { "visitor" }
    sync_state { "pending" }
  end

  factory :wifi_credential do
    tenant { ActsAsTenant.current_tenant }
    check_in
    ssid { "Acme-Guest" }
    sequence(:username) { |n| "guest#{n}" }
    password { "secret-wifi" }
    valid_from { Time.current }
    valid_until { 4.hours.from_now }
  end

  factory :policy do
    tenant { ActsAsTenant.current_tenant }
    kind { "internal" }
    title_i18n { { "fr" => "Règlement interne", "de" => "Hausordnung", "en" => "House rules" } }
    body_i18n { { "fr" => "Texte", "de" => "Text", "en" => "Text" } }
    sequence(:version) { |n| n }
    validity_days { 365 }
  end

  factory :signature do
    tenant { ActsAsTenant.current_tenant }
    visitor
    policy
    policy_version { policy.version }
    locale { "fr" }
    policy_sha256 { policy.content_sha256(locale) }
    image_sha256 { Digest::SHA256.hexdigest("signature fictive") }
    signed_at { Time.current }
    expires_at { 365.days.from_now }
    via { "kiosk" }
  end

  factory :task do
    tenant { ActsAsTenant.current_tenant }
    visit
    label_i18n { { "fr" => "Casque obligatoire", "de" => "Helmpflicht", "en" => "Helmet required" } }
    kind { "ppe" }
  end

  factory :daily_stat do
    tenant { ActsAsTenant.current_tenant }
    site
    visitor_type
    host_user factory: :user
    day { Date.current - 3 }
    visits { 2 }
    arrivals { 1 }
  end

  factory :contractor_stat do
    tenant { ActsAsTenant.current_tenant }
    site
    visitor_type
    day { Date.current - 3 }
    company { "Atome SA" }
    stays { 1 }
    people { 1 }
    minutes { 120 }
  end

  factory :email_template do
    tenant { ActsAsTenant.current_tenant }
    template { "visitor_mailer.invitation" }
    locale { "fr" }
  end

  factory :watchlist_alert do
    tenant { ActsAsTenant.current_tenant }
    watchlist_entry
    visitor
    trigger { "arrival" }
    entry_kind { "banned" }
    match_kind { "strict" }
    score { 1.0 }
  end

  # Point 2 de la fiche V2 : proposition « Corrections du visiteur » (fiche montrée, passage).
  factory :visitor_correction do
    tenant { ActsAsTenant.current_tenant }
    visitor
    check_in { association :check_in, visitor: visitor }
    proposed_changes { { "company" => [ "Ancienne SA", "Nouvelle SA" ] } }
  end

  factory :watchlist_entry do
    tenant { ActsAsTenant.current_tenant }
    first_name { "Max" }
    sequence(:last_name) { |n| "Interdit#{n}" }
    company { "Inconnue SA" }
    kind { "banned" }
    reason { "Motif fictif" }
  end

  # Destinataire figé d'un SMS d'évacuation (URG-07).
  factory :evacuation_sms do
    tenant { ActsAsTenant.current_tenant }
    evacuation
    check_in
    status { "pending" }
  end

  # Pré-annonce depuis Outlook (INT-11, VIS-15).
  factory :inbound_invitation do
    tenant { ActsAsTenant.current_tenant }
    host_user factory: :user
    kind { "request" }
    sequence(:ical_uid_digest) { |n| InboundInvitation.digest("uid-#{n}") }
    sequence(:message_digest) { |n| InboundInvitation.digest("message-#{n}") }
    starts_at { 2.days.from_now.change(hour: 9) }
    duration_min { 60 }
    subject { "Revue de projet" }
    attendees { [ { "name" => "Marie Curie", "email" => "marie@radium.example" } ] }
    received_at { Time.current }
  end

  # Export programmé des statistiques (STA-06).
  factory :scheduled_export do
    tenant { ActsAsTenant.current_tenant }
    user
    frequency { "weekly" }
  end

  factory :evacuation do
    tenant { ActsAsTenant.current_tenant }
    site { create(:site, tenants: [ ActsAsTenant.current_tenant ]) }
    started_at { Time.current }
    drill { true }
  end

  factory :roll_call_mark do
    tenant { ActsAsTenant.current_tenant }
    evacuation
    check_in
    marked_safe_at { Time.current }
    assembly_point { "Parking" }
  end

  factory :notification do
    tenant { ActsAsTenant.current_tenant }
    channel { "email" }
    recipient { "visiteur@exemple.example" }
    template { "visit_invitation" }
    locale { "fr" }
  end

  factory :retention_rule do
    tenant { ActsAsTenant.current_tenant }
    data_type { "visits" }
    days { 365 }
  end

  factory :visit_link do
    tenant { ActsAsTenant.current_tenant }
    visit
    purpose { "sign" }
    token_digest { VisitLink.digest_token(VisitLink.generate_token) }
    uses_left { 1 }
    expires_at { 14.days.from_now }
  end

  # Colis reçu à l'accueil (OPT-01), à retirer par un collaborateur de l'entité.
  factory :parcel do
    tenant { ActsAsTenant.current_tenant }
    site { association :site, tenants: [ tenant ] }
    recipient_user { association :user }
    carrier { "Poste" }
    received_at { Time.current }
  end

  # Présence des employés (OPT-02) : QR personnel et présence pointée sur un site.
  factory :employee_qr_code do
    tenant { ActsAsTenant.current_tenant }
    user
    issued_at { Time.current }
  end

  # Employé déclaré sur un site (V2-1) : source de la liste d'urgence indépendante du pointage.
  factory :site_staff do
    tenant { ActsAsTenant.current_tenant }
    site { association :site, tenants: [ tenant ] }
    sequence(:name) { |n| "Employé déclaré #{n}" }
    department { "Logistique" }
  end

  factory :employee_presence do
    tenant { ActsAsTenant.current_tenant }
    site { association :site, tenants: [ tenant ] }
    user
    arrived_at { Time.current }
    origin { "kiosk" }
  end
end
