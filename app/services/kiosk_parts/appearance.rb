# frozen_string_literal: true

module KioskParts
  # Part « appearance » de la publication de la tablette (V2-17, ADR-0031, contrat du jumeau et de la publication §1) : la mise en
  # page (KioskLayout, brouillon de l'entité sur le site) et les couleurs qu'elle utilise, figées à la publication.
  # Enregistrer la mise en page n'écrit que le brouillon ; la tablette reçoit la part de la version publiée
  # (« appearance » dans l'entité de /kiosk/state), appliquée par le même applicateur que la tablette simulée
  # (app/frontend/kiosk/design/appearance.ts).
  module Appearance
    module_function

    # Brouillon figé : document normalisé (sans donnée personnelle, aucun identifiant séquentiel) et variantes de la
    # couleur de marque effectivement utilisées (choix de l'admin ou calcul), pour que la tablette n'ait rien à calculer.
    # Lecture pure (KioskLayout.draft_for ne crée rien) ; la part apparence n'écrit rien à la publication non plus :
    # freeze! rend le même JSON.
    def preview(site_tenant)
      document = draft_document(site_tenant)
      layout = KioskLayoutDocument.new(document)
      # Bloc « Texte » riche (V2 point 15) : HTML de la tablette (kiosk_html), clé présente seulement si un bloc porte un
      # document ; sinon l'instantané, donc son empreinte, reste celui d'avant.
      html = layout.text_html(text_values(site_tenant))
      { "layout" => document, "primary_light" => layout.primary_light, "primary_dark" => layout.primary_dark,
        "assets" => assets_of(site_tenant), **(html.empty? ? {} : { "html" => html }) }
    end

    # Logo et fond servis : versions (empreinte courte du fichier, comme dans l'URL) ; le fichier
    # lui-même est rattaché à la version publiée par keep!. Changer le logo sur la fiche n'atteint la tablette qu'à
    # « Publier ».
    def assets_of(site_tenant) = site_tenant.theme[:assets].to_h.stringify_keys

    def freeze!(site_tenant) = preview(site_tenant)

    def text_values(site_tenant) = { "tenant.name" => site_tenant.tenant.name, "site.name" => site_tenant.site.name }

    # Ce que la tablette sert sans part apparence publiée (décisions Axionyx 01h28 et 01h49) : EXACTEMENT le GET d'avant,
    # couleurs figées telles qu'elles sont servies, sans mise en page ni variante (« rien ne change à l'écran » prime :
    # la variante sombre n'arrive qu'avec une publication faite par un humain). Jamais le brouillon KioskLayout.
    def served_now(site_tenant)
      { "served" => "as_before", "theme_colors" => site_tenant.theme[:colors].deep_stringify_keys,
        "tenant_colors" => site_tenant.tenant.colors, "assets" => assets_of(site_tenant) }
    end

    # Après la création d'une version (publication, version n°1 ou complétée, retour arrière) : chaque fichier qu'elle
    # sert y est rattaché, pris de la version reprise (retour arrière) ou de la fiche s'il est encore celui-là.
    def keep!(release, site_tenant, source: nil)
      assets = release.part("appearance")&.dig("assets")
      return unless assets.is_a?(Hash)

      assets.each do |kind, version|
        next unless SiteTenant::THEME_ASSETS.key?(kind) && version.is_a?(String)

        blob = source&.theme_asset_blob(version)
        blob ||= site_tenant.public_send(kind).blob if site_tenant.asset_version(kind) == version
        release.keep_theme_asset!(blob)
      end
    end

    def as_before?(part) = part["served"] == "as_before"

    # Retour arrière (revue f1) : le document de la version reprise est revalidé avec les règles d'aujourd'hui.
    def check_snapshot(part)
      return [] if as_before?(part) # couleurs telles que servies avant : rien à revalider

      KioskLayoutDocument.new(part["layout"]).problems.map { |code| message(code) }
    end

    # Version complétée (as_before) : seulement les couleurs figées, posées par la tablette à la place de la lecture
    # directe (KioskApp::HomeController#tenant_json), aucune clé « appearance » : même JSON que le GET d'avant.
    def serve(part, _site_tenant)
      # Version publiée avant le 03/12 03h52 (sans « assets ») : fichiers lus en direct, comme alors.
      files = part["assets"].is_a?(Hash) ? { frozen_assets: part["assets"] } : {}
      return { frozen_colors: part.slice("theme_colors", "tenant_colors"), **files } if as_before?(part)

      # Part entière : le GET de la tablette est l'instantané publié, tel quel ; seule une mise en page d'avant F prend les
      # zones de F (KioskLayoutDocument.upgrade_legacy, F-2), comme le brouillon lu par le Studio.
      layout = part["layout"]
      part = part.merge("layout" => KioskLayoutDocument.upgrade_legacy(layout)) if KioskLayoutDocument.legacy?(layout)
      { appearance: without_docs(part), **files }
    end

    # Revue de code tx-m2 (tranché par Axionyx le 08/12 07h18) : la tablette ne reçoit jamais le SeuilDoc des blocs « Texte »
    # (marques de lien, adresses) : seulement « html » (kiosk_html) et « text ». L'instantané publié, lui, le garde (retour
    # arrière, Studio).
    def without_docs(part)
      layout = part["layout"]
      return part unless layout.is_a?(Hash) && layout["blocks"].is_a?(Array) && layout["blocks"].any? { |b| b.is_a?(Hash) && b.key?("doc") }

      part.merge("layout" => layout.merge("blocks" => layout["blocks"].map { |b| b.is_a?(Hash) ? b.except("doc") : b }))
    end

    # Messages lisibles (langue de la requête) des problèmes du brouillon ; [] si publiable.
    def check(site_tenant)
      KioskLayoutDocument.new(draft_document(site_tenant)).problems.map { |code| message(code) }
    end

    # Regeste ac559e84 (« Annexe essai ») : une mise en page déjà enregistrée gardait SA couleur principale, figée au
    # moment de l'enregistrement ; la couleur copiée ou réglée sur la fiche (site ou entité) n'était jamais publiée. La
    # couleur de marque a UNE source : les réglages (fiche du site, puis entité, puis défaut), relus à chaque aperçu et à
    # chaque publication ; la mise en page n'apporte que gabarits, blocs et variantes choisies.
    def draft_document(site_tenant)
      document = KioskLayout.draft_for(site_tenant).document.deep_dup
      primary = site_tenant.theme[:colors].to_h.stringify_keys["primary"]
      document["theme"] = document["theme"].merge("primary" => primary) if document["theme"].is_a?(Hash) && primary
      KioskLayoutDocument.upgrade_legacy(KioskLayoutDocument.normalize(document))
    end

    # « missing_required:landscape:actions » → kiosk_layout.problems.missing_required (a: landscape, b: actions).
    # Revue ap-m1 (revue de code ba07fed1) : une clé de zone ou un id de bloc VIDE (« zone:landscape: », requête fabriquée) perdait
    # son argument au split (sans limite, Ruby retire les champs vides de la fin) : MissingInterpolationArgument, 500 au
    # lieu de 422. Les champs vides sont gardés ; un argument qui manque encore (ou tous) donne la phrase générale du code.
    def message(code)
      key, *args = code.to_s.split(":", -1)
      values = %i[a b c].zip(args).to_h.compact
      phrase = I18n.t("kiosk_layout.problems.#{key.to_s.tr('-', '_')}", **values, default: other_message(code))
      phrase.include?("%{") ? other_message(code) : phrase # sans aucune valeur, I18n laisse « %{a} » tel quel
    rescue I18n::MissingInterpolationArgument
      other_message(code)
    end

    # Revue ap-m2 (revue de code ba07fed1) : un document fabriqué peut porter des centaines de problèmes (un par id inconnu) ;
    # l'écran en dit DETAILS_MAX, distincts, puis combien il en reste.
    DETAILS_MAX = 5

    def details(problems)
      codes = Array(problems).uniq
      phrases = codes.first(DETAILS_MAX).map { |code| message(code) }
      rest = codes.size - DETAILS_MAX
      rest.positive? ? phrases << I18n.t("kiosk_layout.problems_more", count: rest) : phrases
    end

    def other_message(code) = I18n.t("kiosk_layout.problems.other", code: code)
  end
end
