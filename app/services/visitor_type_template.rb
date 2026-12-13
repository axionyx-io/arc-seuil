# frozen_string_literal: true

# Modèle de parcours réutilisable (ADM-15) : un type de visiteur dupliqué sous une nouvelle clé, ou appliqué à un type
# existant (apply!, après aperçu), avec son parcours, ses
# règles conditionnelles (ADM-14), ses envois, ses champs, ses tâches, ses consignes (KIO-12, vidéo recopiée en nouveau
# fichier) et son questionnaire de pré-visite avec ses documents demandés (VIS-13). Dans la même entité seulement ;
# journalisé comme une création.
#
# Toute colonne de visitor_types (et de form_fields) est soit copiée, soit exclue ici nommément avec sa raison :
# spec/services/visitor_type_template_spec.rb échoue sur une colonne nouvelle qui n'est dans aucune des deux listes.
module VisitorTypeTemplate
  COPIED = %w[send_wifi send_policy send_safety_docs group_visit access_profile print_label announce_default
              task_templates safety_text_i18n safety_doc_i18n safety_frequency questionnaire document_requests label_fields
              requires_approval].freeze # VIS-16 : un modèle de parcours garde l'exigence d'approbation
  EXCLUDED = {
    "id" => "clé technique", "public_id" => "identifiant propre au nouveau type", "tenant_id" => "posé par l'entité courante",
    "key" => "saisie par l'administrateur", "name_i18n" => "saisi par l'administrateur",
    "position" => "placé en fin de liste", "retired_at" => "un type nouveau est actif",
    "active_key" => "colonne générée", "created_at" => "horodatage", "updated_at" => "horodatage",
    # V2-14 : le parcours passe par le brouillon de parcours du modèle (copy_journey_draft!).
    "flow" => "parcours copié par le brouillon de parcours", "flow_rules" => "parcours copié par le brouillon de parcours"
  }.freeze
  FIELD_COPIED = %w[key kind requirement position label_i18n options].freeze
  FIELD_EXCLUDED = {
    "id" => "clé technique", "tenant_id" => "posé par l'entité courante", "visitor_type_id" => "rattaché au nouveau type",
    "created_at" => "horodatage", "updated_at" => "horodatage"
  }.freeze
  # Pièces jointes du type : recopiées en nouveaux fichiers.
  ATTACHMENTS = %w[safety_video].freeze

  class Invalid < StandardError; end
  # Champ de même clé mais d'un autre type dans le modèle : refusé, sinon les réponses déjà enregistrées des visites
  # annoncées seraient relues avec un autre type (liste relue comme texte…).
  class KindConflict < Invalid; end

  module_function

  def duplicate!(source, key:, name_i18n:)
    VisitorType.transaction do
      copy = VisitorType.new(source.attributes.slice(*COPIED).merge(key: key, name_i18n: name_i18n, position: VisitorType.maximum(:position).to_i + 1))
      copy.save!
      source.form_fields.each do |field|
        copy.form_fields.create!(field.attributes.slice(*FIELD_COPIED))
      end
      copy_journey_draft!(source, copy)
      if source.safety_video.attached?
        copy.safety_video.attach(io: StringIO.new(source.safety_video.download), filename: "consignes.mp4", content_type: "video/mp4")
      end
      Seuil::Audit.record("visitor_type.created", subject: copy, after: { "key" => copy.key, "from" => source.key })
      copy
    end
  end

  # Modèle appliqué à un type EXISTANT (ADM-15, plan l.101 « appliqués à un autre type ») : les réglages copiés (COPIED)
  # du modèle remplacent ceux du type ; ses champs sont alignés par clé (ajoutés ou mis à jour, FIELD_COPIED) et les
  # champs propres au type restent (réponses des visites déjà annoncées) ; la vidéo des consignes suit le modèle. Rend
  # les différences ; n'écrit que si `apply` (aperçu d'abord). Même entité seulement ; journalisé. Un champ de même clé
  # mais d'un autre type est nommé dans l'aperçu (kind_conflicts) et l'application est refusée (KindConflict).
  def changes(source, target)
    raise Invalid, "même type" if source.id == target.id
    raise Invalid, "autre entité" unless source.tenant_id == target.tenant_id

    settings = COPIED.reject { |column| source.public_send(column) == target.public_send(column) }
    by_key = target.form_fields.index_by(&:key)
    fields = source.form_fields.each_with_object({ "added" => [], "updated" => [] }) do |field, result|
      current = by_key[field.key]
      next result["added"] << field.key if current.nil?

      result["updated"] << field.key if current.attributes.slice(*FIELD_COPIED) != field.attributes.slice(*FIELD_COPIED)
    end
    conflicts = source.form_fields.select { |field| by_key[field.key] && by_key[field.key].kind != field.kind }.map(&:key)
    video = source.safety_video.attached? ? source.safety_video.blob.checksum : nil
    { "settings" => settings, "fields" => fields, "kept_fields" => by_key.keys - source.form_fields.map(&:key),
      "kind_conflicts" => conflicts,
      "safety_video" => video != (target.safety_video.attached? ? target.safety_video.blob.checksum : nil),
      "journey" => journey_changes(source, target) }
  end

  # Parcours (V2-14, revue E6 M1) : le brouillon du modèle remplace celui du type. replaces_draft = le brouillon du type
  # porte un travail qui serait perdu : il change ET il diffère à la fois du parcours par défaut d'un type neuf et de
  # la dernière version figée du type (qui reste restaurable). Lecture seule.
  def journey_changes(source, target)
    before = JourneyVersion.current_document(target)
    after = JourneyVersion.current_document(source)
    sha = JourneyVersion.digest(before)
    kept = [ JourneyVersion.digest(Journey::Legacy.document_for(VisitorType::DEFAULT_FLOW, [])),
             JourneyVersion.latest_frozen_for(target)&.sha256 ]
    { "replaces_draft" => sha != JourneyVersion.digest(after) && !kept.include?(sha),
      "before" => JourneyVersion.steps_of(before), "after" => JourneyVersion.steps_of(after) }
  end

  def apply!(source, target)
    diff = changes(source, target)
    raise KindConflict, diff["kind_conflicts"].join(", ") if diff["kind_conflicts"].any?

    VisitorType.transaction do
      target.update!(source.attributes.slice(*COPIED))
      by_key = target.form_fields.index_by(&:key)
      source.form_fields.each do |field|
        values = field.attributes.slice(*FIELD_COPIED)
        by_key[field.key] ? by_key[field.key].update!(values.except("key")) : target.form_fields.create!(values) # clé en lecture seule
      end
      copy_journey_draft!(source, target)
      # Jamais de purge (V2 point 18) : l'ancienne vidéo, remplacée ou retirée, est seulement détachée (dependent:
      # false) ; une annulation garde la vidéo d'origine.
      if diff["safety_video"]
        if source.safety_video.attached?
          target.safety_video.attach(io: StringIO.new(source.safety_video.download), filename: "consignes.mp4", content_type: "video/mp4")
        elsif target.safety_video.attached?
          target.safety_video.detach
        end
      end
      Seuil::Audit.record("visitor_type.updated", subject: target,
                                                  after: { "fields" => diff["settings"], "template" => source.public_id,
                                                           "form_fields" => diff["fields"].values.sum(&:size) })
    end
    # La vidéo détachée n'est jamais purgée ici (V2 point 18, recontrôle de 33b55792) : seule SafetyVideoSweepJob (nuit, sous le verrou de publish!) supprime une vidéo que plus aucune version ne cite.
    diff
  end

  # Le parcours du modèle (son brouillon, tel que l'onglet Parcours le montre) devient le brouillon du type copié ou
  # visé (V2-14, E6) ; rien n'est publié. Les champs cités par ses aiguillages ont été copiés juste avant.
  def copy_journey_draft!(source, target)
    JourneyVersion.draft_for(target).save_draft!(JourneyVersion.draft_for(source).document)
  end
end
