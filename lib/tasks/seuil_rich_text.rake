# frozen_string_literal: true

# ADR-0030 : fichiers dérivés du schéma du contenu riche (config/rich_text_schema.yml).
namespace :seuil do
  namespace :rich_text do
    desc "Régénère rich_text.css et rich_text_schema.json depuis config/rich_text_schema.yml"
    task export: :environment do
      RichText::Stylesheet.write!
      puts "#{RichText::Stylesheet::CSS_PATH.relative_path_from(Rails.root)} et " \
           "#{RichText::Stylesheet::JSON_PATH.relative_path_from(Rails.root)} régénérés"
    end
  end
end
