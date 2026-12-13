# frozen_string_literal: true

# Seuil V2 point 11 (Axionyx 02/12 : « l'accueil ne devrait pas être simplement en copie ? ») : adresses en copie d'un
# e-mail (Cc), liste chiffrée comme le destinataire ; une seule ligne `notifications` par message, quota compté une fois.
class AddCcToNotifications < ActiveRecord::Migration[8.1]
  def change
    add_column :notifications, :cc, :text
  end
end
