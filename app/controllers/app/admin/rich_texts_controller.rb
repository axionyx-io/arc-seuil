# frozen_string_literal: true

module App
  module Admin
    # Contenu riche (V2 point 15, ADR-0030) : images de l'éditeur et aperçu « vrai » (rendu serveur de la page, de
    # l'e-mail, du texte et du PDF sur des valeurs d'exemple, sans rien enregistrer). Administrateur de l'entité
    # (settings.manage), comme chaque écran où se saisit un texte personnalisable.
    class RichTextsController < BaseController
      # Envoi d'une image : type jugé sur les octets, dimensions et coût de décodage bornés (UploadCheck, ImageBudget),
      # image réencodée (métadonnées retirées). Une image identique déjà envoyée par l'entité est reprise.
      def create_asset
        authorize current_tenant, :settings?
        file = params[:image]
        check = UploadCheck.call(file, allowed: RichTextAsset::TYPES, max_bytes: RichTextAsset::MAX_BYTES, max_side: ImageBudget::MAX_SIDE)
        return refuse(check.error) unless check.ok?

        file.rewind
        bytes = file.read.to_s.b
        return refuse(:dimensions) if ImageBudget.refusal(check.content_type, bytes)

        data = ImageBudget.reencode(check.content_type, bytes, RichTextAsset::STORED_MAX_SIDE)
        sha = Digest::SHA256.hexdigest(data)
        asset = RichTextAsset.find_by(sha256: sha) || store(data, sha, check.content_type, file)
        render json: { asset: asset_json(asset) }, status: :created
      rescue ImageBudget::Busy
        render json: { error: "busy" }, status: :service_unavailable
      rescue Vips::Error
        refuse(:type)
      end

      # Image pour l'éditeur seulement (les rendus l'incluent eux-mêmes) ; entité courante seulement.
      def show_asset
        authorize current_tenant, :settings?
        asset = RichTextAsset.find_by_public_id!(params.expect(:id))
        response.headers["Cache-Control"] = "private, max-age=3600"
        send_data asset.image.download, type: asset.content_type, disposition: "inline"
      end

      # { doc, profile, context } → page, e-mail, texte (et PDF avec format=pdf). Avec `markdown` à la place de `doc` :
      # reprise d'un fichier Markdown (migration depuis une autre solution), convertie par le serveur (P6) et renvoyée
      # dans `doc` pour l'éditeur.
      def preview
        authorize current_tenant, :settings?
        profile = params.expect(:profile).to_s
        return render(json: { error: "invalid", details: [ "rich_text.bad_profile" ] }, status: :unprocessable_content) unless RichText::Schema.profiles.include?(profile)

        context = params.expect(:context).to_s
        document = if params[:markdown].is_a?(String)
          RichText::MarkdownImporter.from_markdown(params[:markdown].first(RichText::Schema.profile(profile).fetch("text_chars") * 2), profile: profile, context: context)
        else
          RichText::Document.parse(params.require(:doc).to_unsafe_h, profile: profile, context: context)
        end
        options = { values: sample_values, assets: RichTextAsset.resolver, smart_blocks: {} }
        if params[:format] == "pdf"
          return send_data(RichText::PrawnRenderer.render(document, **options), type: "application/pdf", disposition: "inline", filename: "apercu.pdf")
        end

        # kiosk=1 (jumeau du Studio) : même HTML que la tablette, liens rendus en texte (RichText::Translations.kiosk_html).
        kiosk = ActiveModel::Type::Boolean.new.cast(params[:kiosk]) == true
        render json: { html: RichText::HtmlRenderer.render(document, **options, kiosk: kiosk), email: RichText::EmailRenderer.render(document, **options.merge(assets: data_assets)),
                       text: RichText::TextRenderer.render(document, **options), length: document.text_length, doc: document.to_h,
                       max: RichText::Schema.profile(profile).fetch("text_chars") }
      rescue RichText::Document::Invalid => e
        render json: { error: "invalid", details: e.errors }, status: :unprocessable_content
      rescue ArgumentError
        render json: { error: "invalid", details: [ "rich_text.bad_context" ] }, status: :unprocessable_content
      end

      private

      def store(data, sha, content_type, file)
        image = Vips::Image.new_from_buffer(data, "")
        name = File.basename(file.original_filename.to_s).gsub(/[^\p{L}\p{N}._ -]/, "").first(120).presence || "image"
        asset = RichTextAsset.new(filename: name, content_type: content_type, byte_size: data.bytesize, width: image.width,
                                  height: image.height, sha256: sha)
        asset.image.attach(io: StringIO.new(data), filename: "image.#{content_type == 'image/png' ? 'png' : 'jpg'}", content_type: content_type)
        asset.save!
        asset
      end

      def refuse(error)
        render json: { error: "invalid", details: [ "rich_text.image_#{error}" ] }, status: :unprocessable_content
      end

      def asset_json(asset)
        { asset: asset.public_id, sha256: asset.sha256, url: app_admin_rich_text_asset_path(asset.public_id) }
      end

      # Aperçu e-mail dans la page : l'image en data: (la vraie remise l'envoie en pièce jointe cid:).
      def data_assets
        resolver = RichTextAsset.resolver
        lambda do |id, sha|
          found = resolver.call(id, sha)
          found&.merge(cid: nil)
        end
      end

      def sample_values
        # Exemples de l'entité de la SESSION pour « entité » et « site » (jamais Acme SA ni un site d'une autre entité, geste
        # final du 08/12) ; personnes et date : exemples fictifs du schéma.
        RichText::Schema.variables.transform_values { |spec| spec.fetch("sample") }
                        .merge({ "tenant.name" => current_tenant.name, "site.name" => current_tenant.default_site&.name }.compact)
      end
    end
  end
end
