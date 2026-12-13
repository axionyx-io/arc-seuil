# frozen_string_literal: true

# Aperçu du parcours au kiosque (ADM-08) : aucun traitement de fond ne part d'un aperçu, quel que soit le job
# (ApplicationJob, ActionMailer::MailDeliveryJob, ActiveStorage::PurgeJob…). La garde est posée sur
# ActiveJob::Base lui-même (relecture PC1) ; la transaction annulée de KioskApp::BaseController ne couvre pas
# la base de la file (Solid Queue, connexion séparée).
ActiveSupport.on_load(:active_job) do
  before_enqueue { throw :abort if Current.preview? }
end
