# frozen_string_literal: true

# Alerte discrète à la sécurité (SEC-02), sous la portée de l'entité : signal temps réel et e-mails sans nom, hors de la
# requête d'arrivée (G5 PC1).
class WatchlistNotifyJob < ApplicationJob
  queue_as :default

  # uncheckable : « visit » ou « arrival » quand un nom n'a pas pu être comparé (lot du 11/12) ; nil sinon (jobs déjà en
  # file avant ce lot : deux arguments).
  def perform(count, banned, uncheckable = nil)
    WatchlistCheck.deliver!(count, banned, uncheckable)
  end
end
