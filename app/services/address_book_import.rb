# frozen_string_literal: true

# Import du carnet d'adresses depuis l'export d'une autre solution (guide de migration SaaS, CDC §11.1 ; Q-L3-17).
# Lecture et contrôles du fichier : ceux de l'import de visiteurs (VisitorImport, VIS-07 : 2 Mo, 500 lignes, XLSX
# contrôlé avant ouverture, UTF-8, formules refusées, rapport sans valeur). Chaque ligne valable devient une fiche du
# carnet visé (partagé de l'entité, ou personnel de l'hôte, VIS-10), sauf si le carnet a déjà la même personne
# (Visitor.match_in : même nom, et même e-mail ou même entreprise), y compris plus haut dans le même fichier.
# L'aperçu exécute exactement le même import dans une transaction annulée : ses comptes sont ceux de l'application.
class AddressBookImport
  Result = Data.define(:created, :duplicates, :errors, :fatal)

  def initialize(file, owner: nil)
    @file = file
    @owner = owner # nil : carnet partagé de l'entité ; un User : son carnet personnel
  end

  def call(apply:)
    parsed = VisitorImport.new(@file).call
    return Result.new(created: 0, duplicates: 0, errors: [], fatal: parsed.fatal) if parsed.fatal

    created = duplicates = 0
    Visitor.transaction(requires_new: true) do
      book = @owner ? Visitor.listed.owned_by(@owner) : Visitor.listed.shared
      parsed.rows.each do |row|
        if Visitor.match_in(book, row)
          duplicates += 1
        else
          Visitor.create!(row.merge("owner_user" => @owner))
          created += 1
        end
      end
      raise ActiveRecord::Rollback unless apply
    end
    Result.new(created: created, duplicates: duplicates, errors: parsed.errors, fatal: nil)
  end
end
