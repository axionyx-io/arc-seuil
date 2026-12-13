# frozen_string_literal: true

# Plusieurs entrées par site (ADM-16), comme les points de rassemblement (URG-03) : liste du bâtiment dans
# sites.entrances [{ key, name_i18n, waiting_area_i18n, notify_emails }], la première étant l'entrée par défaut. Le
# kiosque appartient à une entrée ; le passage garde l'entrée où il a été enregistré. Données existantes : une entrée
# « principale » par site, à laquelle appartiennent tous les kiosques et tous les passages.
class AddEntrancesToSites < ActiveRecord::Migration[8.1]
  DEFAULT = [ { "key" => "principale", "name_i18n" => { "fr" => "Entrée principale", "de" => "Haupteingang", "en" => "Main entrance" },
                "waiting_area_i18n" => {}, "notify_emails" => [] } ].freeze

  def up
    add_column :sites, :entrances, :json
    add_column :sites, :retired_entrance_keys, :json # clés retirées, jamais réutilisées (des passages les portent)
    add_column :kiosks, :entrance_key, :string, limit: 32
    add_column :check_ins, :entrance_key, :string, limit: 32
    execute "UPDATE sites SET entrances = #{connection.quote(JSON.generate(DEFAULT))}"
    execute "UPDATE kiosks SET entrance_key = 'principale'"
    execute "UPDATE check_ins SET entrance_key = 'principale'"
  end

  def down
    remove_column :check_ins, :entrance_key
    remove_column :kiosks, :entrance_key
    remove_column :sites, :retired_entrance_keys
    remove_column :sites, :entrances
  end
end
