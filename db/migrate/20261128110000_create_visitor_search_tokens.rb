# frozen_string_literal: true

# Recherche du carnet par début de mot (VIS-10, ordre d'Axionyx du 28/11, lot C) : un jeton par mot
# du nom, du prénom et de l'entreprise, les 3 premières lettres normalisées, chiffré de façon déterministe comme
# name_normalized (ADR-0005 : égalité stricte en SQL, jamais en clair) ; supprimé avec la fiche (clé étrangère en
# cascade : la purge supprime les visiteurs par `delete`).
# La migration ne crée que la table (instantané, aucun verrou sur visitors). Les fiches EXISTANTES reçoivent leurs jetons
# par la tâche relançable `bin/rails seuil:visitors:search_tokens` (par lots, docs/exploitation.md) : un remplissage dans
# la migration durait 362 s pour 10 000 fiches (mesuré le 28/11), au-delà du délai des migrations sur un grand carnet.
class CreateVisitorSearchTokens < ActiveRecord::Migration[8.1]
  def up
    create_table :visitor_search_tokens do |t|
      t.references :tenant, null: false, foreign_key: true, index: false
      t.references :visitor, null: false, foreign_key: { on_delete: :cascade }
      t.string :token, null: false, limit: 255
    end
    add_index :visitor_search_tokens, %i[tenant_id token]
  end

  # Table entière : l'index (tenant_id, token) sert aussi la clé étrangère de tenant_id, il ne se retire pas seul.
  def down
    drop_table :visitor_search_tokens
  end
end
