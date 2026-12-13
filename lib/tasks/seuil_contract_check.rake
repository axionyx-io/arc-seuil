# frozen_string_literal: true

# Contrôle d'un contrat d'interface supposé contre le système réel (INT-02 Exos, INT-04 UniFi ; ContractCheck).
#   bin/contract-check exos             rapport seulement (tmp/contract-check/), code de sortie 1 si non concordant
#   bin/contract-check unifi --confirm  et, si concordant contre un système réel, passe le contrat à verified: true
namespace :seuil do
  desc "Rejoue un contrat supposé contre le système réel : seuil:contract_check[exos|unifi|sms] (CONFIRM=1 pour le confirmer)"
  task :contract_check, [ :domain ] => :environment do |_t, args|
    report = ContractCheck.run(args[:domain].to_s)
    dir = Rails.root.join("tmp/contract-check")
    FileUtils.mkdir_p(dir)
    file = dir.join("#{report.domain}-#{report.checked_at.utc.strftime('%Y%m%dT%H%M%SZ')}.md")
    File.write(file, report.to_markdown)
    puts report.to_markdown
    puts "Rapport : #{file.relative_path_from(Rails.root)}"
    if ENV["CONFIRM"] == "1"
      ContractCheck.confirm!(report)
      puts "Contrat #{report.domain} confirmé (verified: true). Joignez le rapport à la demande de fusion et faites relire le commit."
    end
    abort "Contrat #{report.domain} NON CONCORDANT" unless report.ok?
  rescue ArgumentError => e # domaine inconnu, configuration absente (URL, clé), HTTP en clair
    abort "bin/contract-check : #{e.message}"
  rescue ContractCheck::Refused => e
    abort "Confirmation refusée : #{e.message}"
  end
end
