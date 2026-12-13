# frozen_string_literal: true

# Journal d'audit (SECU-06) : à la fin de chaque requête ou tâche, une file d'événements en attente qui n'a pas été
# vidée (transaction interrompue) est jetée, jamais écrite par l'unité de travail suivante du même fil
# (Seuil::Audit.discard_pending!).
Rails.application.executor.to_complete { Seuil::Audit.discard_pending! }
