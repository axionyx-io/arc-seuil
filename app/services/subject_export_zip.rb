# frozen_string_literal: true

require "zip"

# Export complet d'une personne (RGPD-04 × VIS-13) : une archive ZIP avec le document de l'export (donnees.json, qui
# fait foi, et donnees.pdf, le même contenu lisible) et les DOCUMENTS qu'elle a déposés par le questionnaire de
# pré-visite (assurance, certificat…), déchiffrés depuis le stockage. Seulement ceux de CETTE personne dans l'entité
# courante (VisitorDocument est scopé par entité, DataSubject#documents part de ses participations). L'archive est
# produite EN MÉMOIRE (Zip::OutputStream.write_buffer) et envoyée telle quelle : aucun fichier en clair sur disque.
class SubjectExportZip
  def initialize(data, documents)
    @data = data
    @documents = documents
  end

  def render
    Zip::OutputStream.write_buffer(StringIO.new) do |zip|
      zip.put_next_entry("donnees.json")
      zip.write(JSON.pretty_generate(@data))
      zip.put_next_entry("donnees.pdf")
      zip.write(SubjectExportPdf.new(@data).render)
      @documents.each do |document|
        zip.put_next_entry(document[:path])
        zip.write(document[:bytes])
      end
    end.string
  end
end
