# frozen_string_literal: true

module Seuil
  module Adapters
    module Printing
      # Imprimante d'un site.
      Printer = Data.define(:name, :site, :kind)
    end
  end
end
