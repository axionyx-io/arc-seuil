# frozen_string_literal: true

# URG-01, REC-05 (sécurité des personnes ; constat d'Axionyx cadré par Axionyx le 28/11 20h35, règle 5) : une
# personne déjà présente refaisait « sans rendez-vous » (même nom + e-mail, donc même fiche) : deux passages OUVERTS, deux
# badges actifs, deux lignes sur la liste d'urgence. Au plus UN passage ouvert par fiche visiteur et par site, garanti
# par la BASE (colonne générée + index unique, comme la présence ouverte d'un employé et l'évacuation ouverte d'un site) :
# deux arrivées simultanées ne font jamais deux passages ouverts.
#
# Doublons déjà ouverts (une base client peut en avoir), traités AVANT l'index et sans perte : pour chaque fiche et
# chaque site, le passage ouvert le PLUS ANCIEN reste ouvert ; chaque autre est fermé à sa propre heure d'arrivée
# (aucune durée de présence inventée), avec l'origine de départ explicite « duplicate », l'heure d'enregistrement de la
# clôture, et une ligne d'audit check_in.left (origine « duplicate », passage gardé) dans la chaîne de son entité ; le
# badge et le Wi-Fi du doublon sont retirés comme à un départ (en job). Rien n'est supprimé : passages, signatures et
# marquages de l'appel restent. Compte de migration (ADR-0006) ; le compte applicatif n'a ni ALTER ni accès à ce DDL.
class AddOneOpenCheckInIndex < ActiveRecord::Migration[8.1]
  ORIGIN = "duplicate"

  def up
    close_open_duplicates!
    ensure_no_open_duplicates!
    add_column :check_ins, :open_visitor_id, :virtual, type: :bigint,
                                                       as: "(case when (`left_at` is null) then `visitor_id` end)", stored: true
    add_index :check_ins, %i[tenant_id site_id open_visitor_id], unique: true, name: "index_check_ins_one_open"
  end

  def down
    remove_index :check_ins, name: "index_check_ins_one_open"
    remove_column :check_ins, :open_visitor_id
  end

  private

  def close_open_duplicates!
    groups = select_rows(<<~SQL.squish)
      SELECT tenant_id, site_id, visitor_id FROM check_ins WHERE left_at IS NULL
      GROUP BY tenant_id, site_id, visitor_id HAVING COUNT(*) > 1
    SQL
    groups.each do |tenant_id, site_id, visitor_id|
      tenant = Tenant.find(tenant_id)
      ActsAsTenant.with_tenant(tenant) do
        kept, *extra = CheckIn.where(site_id: site_id, visitor_id: visitor_id, left_at: nil).order(:arrived_at, :id).to_a
        extra.each { |check_in| close_duplicate!(check_in, kept) }
      end
    end
    say "passages ouverts en double fermés : #{groups.size} fiche(s)" if groups.any?
  end

  # Fermeture EN BASE, par une mise à jour conditionnelle : jamais par
  # update! (une validation du modèle sur une ligne ancienne refuserait la clôture, et la garde d'avant jugeait l'état
  # EN MÉMOIRE, déjà modifié : le doublon restait ouvert et la création de l'index échouait). La ligne d'audit est
  # écrite dans la même transaction : pas de clôture sans trace. Seuls les effets extérieurs (badge, Wi-Fi) sont
  # tolérés en échec. Rend vrai si cette ligne a été fermée ici.
  def close_duplicate!(check_in, kept)
    closed = CheckIn.transaction do
      count = CheckIn.where(id: check_in.id, left_at: nil)
                     .update_all([ "left_at = arrived_at, departure_origin = ?, left_recorded_at = ?, updated_at = ?", ORIGIN, Time.current, Time.current ]) # rubocop:disable Rails/SkipsModelValidations
      if count == 1
        Seuil::Audit.record("check_in.left", subject: check_in, actor: "maintenance", after: { "origin" => ORIGIN, "kept" => kept.public_id })
      end
      count == 1
    end
    after_departure_effects!(check_in.reload) if closed
    closed
  end

  def after_departure_effects!(check_in)
    ArrivalRecorder.after_departure!(check_in)
  rescue StandardError => e
    Rails.logger.warn({ event: "check_in.duplicate_effects_failed", error: e.class.name }.to_json) # effets extérieurs seulement
  end

  # Contre-vérification EN BASE avant l'index : plus aucun doublon ouvert, sinon arrêt clair (jamais un index à moitié).
  def ensure_no_open_duplicates!
    left = select_value(<<~SQL.squish).to_i
      SELECT COUNT(*) FROM (SELECT 1 FROM check_ins WHERE left_at IS NULL
      GROUP BY tenant_id, site_id, visitor_id HAVING COUNT(*) > 1) duplicates
    SQL
    raise "#{left} fiche(s) gardent plusieurs passages ouverts : index non créé" if left.positive?
  end
end
