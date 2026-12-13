# frozen_string_literal: true

namespace :seuil do
  desc "Instance de présentation seulement (SEUIL_SHOWCASE=1) : sociétés fictives « Votre entreprise » et « Entité partenaire », " \
       "historique de 90 jours et journée du jour qui avance (relancer chaque heure)"
  task showcase: :environment do
    abort "seuil:showcase est réservé à une instance de présentation : SEUIL_SHOWCASE=1" unless ENV["SEUIL_SHOWCASE"] == "1"
    abort "seuil:showcase ne tourne jamais en test" if Rails.env.test?

    require Rails.root.join("db/seeds/showcase").to_s
    AuditAnchor.ensure_global!
    Seuil::Seeds::Showcase.new.run
  end
end

namespace :seuil do
  desc "Annuaire OpenLDAP de l'instance de présentation, tiré de db/seeds/showcase_directory.yml (LDIF sur la sortie " \
       "standard ; argument facultatif : annuaire en place dont les lignes userPassword sont reprises telles quelles)"
  task :showcase_ldif, [ :keep_from ] => :environment do |_task, args|
    require Rails.root.join("db/seeds/showcase").to_s
    $stdout.write(Seuil::Seeds::ShowcaseLdif.call(keep_from: args[:keep_from].presence))
  end
end
