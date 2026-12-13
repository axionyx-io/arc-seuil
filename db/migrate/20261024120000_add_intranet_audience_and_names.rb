# frozen_string_literal: true

# VIS-12 : l'annonce d'une visite d'entreprise vise des équipes (public transmis à l'intranet) et, si l'entité l'active,
# porte les noms des visiteurs (désactivé par défaut, Q-L2-13 / Q-L3-7 ; le visiteur en est informé dans l'invitation).
class AddIntranetAudienceAndNames < ActiveRecord::Migration[8.1]
  def change
    add_column :visits, :announcement_audience, :string, limit: 120, after: :announcement_title
    add_column :tenants, :intranet_visitor_names, :boolean, null: false, default: false, after: :privacy_text
  end
end
