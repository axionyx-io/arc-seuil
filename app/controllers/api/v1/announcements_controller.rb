# frozen_string_literal: true

require "builder"

module Api
  module V1
    # Annonces des visites d'entreprise pour l'intranet (INT-05) : visites « à annoncer » de l'entité du jeton, des 30
    # prochains jours, en JSON ou en RSS 2.0 ; contenu minimal (titre, date, site, entreprise visiteuse).
    class AnnouncementsController < BaseController
      before_action { require_scope!(:read) }

      def index
        items = IntranetAnnouncements.feed
        # ActionController::API n'inclut pas respond_to : RSS sur demande explicite, JSON sinon.
        return render(xml: rss(items), content_type: "application/rss+xml") if request.format.rss?

        render json: { items: items.map(&:to_h) }
      end

      private

      def rss(items)
        xml = Builder::XmlMarkup.new
        xml.instruct!
        xml.rss(version: "2.0") do
          xml.channel do
            xml.title "#{Current.tenant.name} — visites annoncées"
            xml.link request.base_url
            xml.description "Arc Seuil"
            items.each do |item|
              xml.item do
                xml.title item.title
                xml.guid item.id, isPermaLink: "false"
                xml.pubDate item.starts_at.rfc2822
                xml.description [ item.site, item.company, item.audience, item.visitors.join(", ").presence ].compact.join(" — ")
              end
            end
          end
        end
      end
    end
  end
end
