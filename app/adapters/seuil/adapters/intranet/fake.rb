# frozen_string_literal: true

module Seuil
  module Adapters
    module Intranet
      # Intranet en mémoire : les annonces publiées composent un flux JSON.
      class Fake < Base
        def initialize(**)
          super()
          @published = {}
        end

        def publish(announcement)
          raise Error, "titre manquant" if announcement.title.to_s.strip.empty?

          @published[announcement.id] = announcement
          PublicationRef.new(id: announcement.id, status: "published")
        end

        def unpublish(publication_ref)
          @published.delete(publication_ref.id)
          publication_ref.with(status: "removed")
        end

        def feed
          { items: @published.values.sort_by { |a| a.starts_at || Time.at(0) }.map(&:to_h) }
        end

        def healthy?
          true
        end
      end
    end
  end
end
