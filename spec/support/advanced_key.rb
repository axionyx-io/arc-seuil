# frozen_string_literal: true

# Identifiants internes repliés sous « Avancé » (app/frontend/app/components/AdvancedKey.vue) :
# comme un administrateur, la spec ouvre le repli (clic sur son résumé) avant de saisir l'identifiant.
module AdvancedKeyHelpers
  def advanced_key_field(label, nth: :first)
    fields = all(:field, label, visible: :all, minimum: 1)
    field = nth == :last ? fields.last : fields.first
    details = field.find(:xpath, "ancestor::details[1]", visible: :all)
    details.find("summary").click unless details[:open]
    field
  end

  def fill_in_advanced(label, with:, nth: :first)
    advanced_key_field(label, nth: nth).fill_in(with: with)
  end
end

RSpec.configure { |config| config.include AdvancedKeyHelpers, type: :system }
