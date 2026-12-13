# frozen_string_literal: true

# Contrôle de la liste de surveillance à la pré-annonce (SEC-02), sous la portée de l'entité de la visite, en job :
# l'écran de l'hôte ou de la réception ne dépend jamais d'une correspondance.
class WatchlistCheckJob < ApplicationJob
  queue_as :default

  def perform(visit)
    WatchlistCheck.visit!(visit)
  end
end
