# frozen_string_literal: true

# Liste de tâches d'un visiteur pour une visite (VIS-11), sous la portée de l'entité : copiée depuis le modèle du type
# de visiteur à la première lecture (elle ne change plus ensuite, même si le modèle change), puis confirmée par CE
# visiteur, par lien, au kiosque ou au poste d'accueil. Chaque visiteur d'une visite de groupe a sa propre liste : la
# confirmation de l'un ne vaut jamais pour un autre (G5 PC2 lot 3). Les tâches sont désignées par leur rang (« t0 », « t1 »…) : jamais d'id en clair.
module TaskList
  module_function

  def for(visit, visitor)
    tasks = visit.tasks.where(visitor: visitor).order(:id).to_a
    return tasks if tasks.any? || visit.visitor_type.task_templates.blank?

    Task.transaction do
      visit.lock!
      existing = visit.tasks.where(visitor: visitor).order(:id).to_a
      next existing if existing.any?

      visit.visitor_type.task_templates.map do |template|
        Task.create!(visit: visit, visitor: visitor, label_i18n: template["label_i18n"], kind: template["kind"], required: template["required"])
      end
    end
  end

  # Tâches à présenter : [{ id: "t0", label:, kind:, required:, confirmed: }].
  def present(tasks, locale = I18n.locale)
    tasks.each_with_index.map do |task, index|
      { id: "t#{index}", label: label(task.label_i18n, locale), kind: task.kind, required: task.required, confirmed: task.confirmed? }
    end
  end

  # Modèle d'un type (visiteur sans rendez-vous, avant toute visite) sous la même forme.
  def present_templates(type, locale = I18n.locale)
    type.task_templates.each_with_index.map do |task, index|
      { id: "t#{index}", label: label(task["label_i18n"], locale), kind: task["kind"], required: task["required"], confirmed: false }
    end
  end

  # Confirme les tâches désignées ; rend les obligatoires encore non confirmées.
  def confirm!(tasks, ids, via:)
    chosen = Array(ids).map(&:to_s)
    tasks.each_with_index do |task, index|
      next if task.confirmed? || !chosen.include?("t#{index}")

      task.update!(confirmed_at: Time.current, confirmed_via: via)
      Seuil::Audit.record("task.confirmed", subject: task.visit, after: { "task" => "t#{index}", "via" => via, "kind" => task.kind })
    end
    tasks.select { |task| task.required && !task.confirmed? }
  end

  def missing_required?(tasks, ids)
    chosen = Array(ids).map(&:to_s)
    tasks.each_with_index.any? { |task, index| task.required && !task.confirmed? && !chosen.include?("t#{index}") }
  end

  def label(translations, locale)
    translations[locale.to_s].presence || translations["fr"].presence || translations.values.compact_blank.first
  end
end
