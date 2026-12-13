# frozen_string_literal: true

# Jeton de recherche du carnet par début de mot (VIS-10, ordre d'Axionyx du 28/11, lot C) : les
# 3 premières lettres normalisées d'un mot du nom, du prénom ou de l'entreprise d'un visiteur, chiffrées de façon
# DÉTERMINISTE comme name_normalized (ADR-0005 : égalité stricte en SQL, aucune valeur en clair, mêmes clés). La
# recherche trouve par jeton les fiches candidates, puis affine en mémoire sur ces seules fiches (Visitor.search_prefix) :
# le carnet n'est jamais déchiffré en masse. Un jeton ne dit que 3 lettres d'un mot (pas sa longueur, pas le reste) ;
# des fiches qui partagent un jeton se reconnaissent entre elles dans un vidage, comme deux homonymes partagent déjà leur
# name_normalized. Reconstruits à chaque changement de nom ou d'entreprise (anonymisation comprise : « — » ne donne aucun
# jeton), supprimés avec la fiche (clé étrangère en cascade).
class VisitorSearchToken < ApplicationRecord
  include TenantScoped

  LENGTH = 3

  encrypts :token, deterministic: true

  belongs_to :visitor

  # Jetons d'une fiche : un par mot distinct d'au moins LENGTH lettres.
  def self.for(*parts)
    parts.flat_map { |part| Visitor.normalize_name(part).split }.select { |word| word.length >= LENGTH }.map { |word| word[0, LENGTH] }.uniq
  end

  BATCH = 500

  # Remplissage des fiches existantes de l'entité courante (VisitorSearchTokensJob, tâche seuil:visitors:search_tokens) :
  # lots de BATCH fiches par identifiant croissant, chacun dans sa transaction ; les fiches du lot sont verrouillées le
  # temps du lot (FOR UPDATE : un renommage concurrent attend quelques millisecondes au lieu de laisser des jetons
  # périmés), leurs jetons effacés puis réécrits (insert_all!, chiffrés comme par create!). Relançable et idempotent :
  # `from_id` reprend après une interruption ; `max_batches` borne un passage. Rend [fiches, jetons, dernier
  # identifiant, terminé].
  def self.backfill!(from_id: 0, batch: BATCH, max_batches: nil)
    visitors = tokens = batches = 0
    last_id = from_id
    loop do
      return [ visitors, tokens, last_id, false ] if max_batches && batches >= max_batches

      done = transaction do
        rows = Visitor.where("id > ?", last_id).order(:id).limit(batch).lock.select(:id, :tenant_id, :first_name, :last_name, :company).to_a
        next true if rows.empty?

        where(visitor_id: rows.map(&:id)).delete_all
        records = rows.flat_map do |visitor|
          self.for(visitor.last_name, visitor.first_name, visitor.company).map { |token| { tenant_id: visitor.tenant_id, visitor_id: visitor.id, token: token } }
        end
        insert_all!(records) if records.any? # rubocop:disable Rails/SkipsModelValidations
        visitors += rows.size
        tokens += records.size
        last_id = rows.last.id
        false
      end
      batches += 1
      return [ visitors, tokens, last_id, true ] if done
    end
  end

  # Un passage pour une entité, sous sa portée : reprend après son dernier identifiant traité, l'enregistre, et pose la
  # marque « terminé » quand il ne reste aucune fiche. Rend le résultat de backfill!.
  def self.fill_tenant!(tenant, from_id: tenant.visitor_search_tokens_last_id, batch: BATCH, max_batches: nil)
    result = ActsAsTenant.with_tenant(tenant) { backfill!(from_id: from_id, batch: batch, max_batches: max_batches) }
    tenant.update_columns(visitor_search_tokens_last_id: result[2], # rubocop:disable Rails/SkipsModelValidations
                          visitor_search_tokens_ready_at: result[3] ? Time.current : nil)
    result
  end

  # Jamais de DELETE sur une plage vide (fusion du lot C, CI e9572e82 : deadlocks sous charge à /kiosk/check_ins) : un
  # DELETE … WHERE visitor_id = <nouvelle fiche> pose un verrou d'écart jusqu'au bout de l'index, et deux arrivées
  # simultanées qui insèrent ensuite leurs jetons s'attendent l'une l'autre. Les anciens jetons sont donc lus par une
  # lecture cohérente (sans verrou) puis effacés par leur clé primaire (verrous de ligne seulement).
  def self.rebuild!(visitor)
    stale = where(visitor_id: visitor.id).pluck(:id)
    where(id: stale).delete_all if stale.any?
    self.for(visitor.last_name, visitor.first_name, visitor.company).each { |token| create!(visitor: visitor, tenant_id: visitor.tenant_id, token: token) }
  end
end
