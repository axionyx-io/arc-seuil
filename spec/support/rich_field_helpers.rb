# frozen_string_literal: true

# Champs en contenu riche par langue (V2 point 15, RichTranslationsField : data-testid « rich-<name> », un onglet par
# langue, éditeur ProseMirror) : comme un administrateur, la spec choisit la langue, clique dans l'éditeur, efface et tape.
module RichFieldHelpers
  def rich_editor(name, locale: "fr")
    field = find("[data-testid='rich-#{name}']")
    field.find("##{name}-tab-#{locale}").click if field.has_css?("##{name}-tab-#{locale}", wait: 0)
    field.find(".ProseMirror")
  end

  # keys : texte, ou suite de touches Capybara (« [ :control, "b" ] » pour le gras).
  def type_rich(name, *keys, locale: "fr")
    editor = rich_editor(name, locale: locale)
    editor.click
    editor.send_keys([ :control, "a" ], :backspace, *keys)
  end
end

RSpec.configure { |config| config.include RichFieldHelpers, type: :system }
