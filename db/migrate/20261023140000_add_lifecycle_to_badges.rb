# frozen_string_literal: true

# Cycle de vie du badge (REC-05, REC-06) : personne et badge côté contrôle d'accès, échéance, demande de retrait,
# file de reprise (prochaine tentative, début des échecs, alerte) et système qui a émis le badge (jamais un faux
# « connecté » : un badge émis par le simulateur le dit).
class AddLifecycleToBadges < ActiveRecord::Migration[8.1]
  def change
    change_table :badges, bulk: true do |t|
      t.string :person_ref, after: :external_ref
      t.string :adapter, limit: 32, after: :access_profile
      t.datetime :valid_until, precision: 6, after: :issued_at
      t.datetime :revoke_requested_at, precision: 6, after: :valid_until
      t.string :revoke_reason, limit: 32, after: :revoke_requested_at
      t.datetime :next_attempt_at, precision: 6, after: :attempts
      t.datetime :failing_since, precision: 6, after: :next_attempt_at
      t.datetime :alerted_at, precision: 6, after: :failing_since
      t.index %i[tenant_id valid_until]
    end
  end
end
