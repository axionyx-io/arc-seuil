# frozen_string_literal: true

# Alerte discrète à la sécurité (SEC-02) : une correspondance avec la liste de surveillance attend son traitement dans
# Arc Seuil. Le message ne contient ni nom, ni entreprise, ni motif, ni visite (NOT-04) : seulement le nombre d'alertes
# et s'il s'agit d'une personne interdite ; le détail se lit dans Arc Seuil, où chaque lecture est journalisée.
class SecurityMailer < ApplicationMailer
  def watchlist_alert
    @tenant = params[:tenant]
    @count = params[:count].to_i
    @banned = params[:banned] == true
    @uncheckable = params[:uncheckable].to_s.presence_in(%w[visit arrival])
    mail(subject: t(".subject"))
  end
end
