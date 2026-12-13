# frozen_string_literal: true

namespace :seuil do
  namespace :hosting do
    desc "RGPD-06 : région du stockage des fichiers (Suisse ou UE en édition Cloud), lue dans la configuration"
    task check: :environment do
      result = Seuil::HostingRegion.check(ENV)
      if !result.applicable
        puts "Région d'hébergement : sans objet (#{result.reason}, édition Community : le client héberge)"
      elsif result.ok
        puts "Région d'hébergement : #{result.region} (#{result.place}, #{result.country}, #{result.provider}) — admise"
      else
        abort "Région d'hébergement REFUSÉE : #{result.reason}"
      end
    end
  end
end
