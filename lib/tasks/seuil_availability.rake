# frozen_string_literal: true

# Disponibilité de l'édition Cloud (DISP-01) : rapport mensuel et page d'état, depuis le journal de la sonde externe
# (script/ops/sonde-disponibilite.sh) et la liste des maintenances annoncées (JSON : [{from, to, announced_at}]).
namespace :seuil do
  namespace :availability do
    load_inputs = lambda do |samples_path, maintenances_path|
      journal = File.open(samples_path) { |io| Seuil::Availability.read_journal(io) }
      maintenances = maintenances_path.present? ? Seuil::Availability.parse_maintenances(JSON.parse(File.read(maintenances_path))) : []
      { samples: journal.samples, rejected: journal.rejected, maintenances: maintenances }
    end

    desc "Rapport mensuel (JSON) : seuil:availability:report[AAAA-MM,mesures.jsonl,maintenances.json]"
    task :report, [ :month, :samples, :maintenances ] => :environment do |_t, args|
      abort "usage : bin/rails \"seuil:availability:report[2026-12,mesures.jsonl]\"" if args[:month].blank? || args[:samples].blank?

      puts JSON.pretty_generate(Seuil::Availability.new(**load_inputs.call(args[:samples], args[:maintenances])).report(args[:month]))
    end

    desc "Page d'état statique : seuil:availability:status_page[mesures.jsonl,sortie.html,maintenances.json]"
    task :status_page, [ :samples, :out, :maintenances ] => :environment do |_t, args|
      abort "usage : bin/rails \"seuil:availability:status_page[mesures.jsonl,public-etat/index.html]\"" if args[:samples].blank? || args[:out].blank?

      File.write(args[:out], Seuil::Availability::StatusPage.new(**load_inputs.call(args[:samples], args[:maintenances])).render)
      puts "Page d'état écrite : #{args[:out]}"
    end
  end
end
