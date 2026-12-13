# frozen_string_literal: true

# Import des employés déclarés d'un site (V2-1, décisions Q1 et E1 d'Axionyx), CSV ou Excel (.xlsx) : mêmes contrôles
# de fichier que l'import de visiteurs (VisitorImport, VIS-07 : 2 Mo, 500 lignes, XLSX contrôlé avant ouverture par roo,
# UTF-8, formules refusées, rapport sans valeur). Colonnes : Prénom, Nom (obligatoire), Service. Une personne déjà
# déclarée sur le site (même nom, casse et espaces ignorés), y compris plus haut dans le fichier, est un doublon.
# L'aperçu exécute exactement le même import dans une transaction annulée. Rien d'importé n'est journalisé.
class SiteStaffImport
  # Lecture du fichier : celle de VisitorImport, avec les colonnes des employés.
  class Reader < VisitorImport
    FIELDS = %w[first_name last_name department].freeze
    HEADERS_SCOPE = "app.site_staff.import.headers"
  end

  Result = Data.define(:created, :duplicates, :errors, :fatal)

  def initialize(file, site:)
    @file = file
    @site = site
  end

  def call(apply:)
    parsed = Reader.new(@file).call
    return Result.new(created: 0, duplicates: 0, errors: [], fatal: parsed.fatal) if parsed.fatal

    created = duplicates = 0
    SiteStaff.transaction(requires_new: true) do
      known = SiteStaff.current.where(site: @site).map { |staff| SiteStaff.key(staff.name) }.to_set
      parsed.rows.each do |row|
        name = [ row["first_name"], row["last_name"] ].compact_blank.join(" ")
        next duplicates += 1 unless known.add?(SiteStaff.key(name))

        SiteStaff.create!(site: @site, name: name, department: row["department"])
        created += 1
      end
      raise ActiveRecord::Rollback unless apply
    end
    Result.new(created: created, duplicates: duplicates, errors: parsed.errors, fatal: nil)
  end
end
