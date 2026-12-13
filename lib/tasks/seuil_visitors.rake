# frozen_string_literal: true

namespace :seuil do
  namespace :visitors do
    # Jetons de recherche par début de mot des fiches existantes (VIS-10) : fait d'office par
    # VisitorSearchTokensJob ; à la main pour reprendre ou refaire une entité, à volonté (idempotent). Par entité et par
    # lots de 500 fiches ; FROM_ID reprend après une interruption (dernier identifiant affiché), TENANT=<slug> limite à
    # une entité ; pose la marque « terminé » de l'entité à la fin. Compte applicatif suffisant (DML seulement). Rien
    # n'est affiché d'une fiche : comptes et identifiants techniques seulement.
    desc "Remplit les jetons de recherche par début de mot du carnet (relançable) : seuil:visitors:search_tokens [TENANT=slug] [FROM_ID=n]"
    task search_tokens: :environment do
      abort "FROM_ID reprend UNE entité : précisez TENANT=<slug>" if ENV["FROM_ID"].present? && ENV["TENANT"].blank?
      tenants = ENV["TENANT"].present? ? Tenant.where(slug: ENV["TENANT"]) : Tenant.order(:id)
      from_id = ENV.fetch("FROM_ID", "0").to_i
      tenants.find_each do |tenant|
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        visitors, tokens, last_id, = VisitorSearchToken.fill_tenant!(tenant, from_id: from_id) # marque « terminé » à la fin
        elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1)
        puts "#{tenant.slug} : #{visitors} fiches, #{tokens} jetons, dernier identifiant #{last_id}, #{elapsed} s"
      end
    end
  end
end
