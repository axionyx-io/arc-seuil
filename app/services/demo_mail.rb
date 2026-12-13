# frozen_string_literal: true

# E-mails de l'instance de DÉMONSTRATION lisibles dans « Envois » (ordre d'Axionyx du 28/11, lot C) :
# la boîte de réception de la démonstration est interne et non exposée, le présentateur ne pouvait montrer aucun e-mail
# (invitation, hôte prévenu, rappel, colis, export). En démonstration SEULEMENT, l'e-mail remis est gardé tel que reçu
# (objet, partie texte, noms et types des pièces jointes ; jamais leur contenu), CHIFFRÉ sur sa ligne
# (notifications.demo_body, comme le texte d'un SMS de démonstration, ADR-0028 §4 de l'addendum) ; « Envois »
# (administrateur seulement) le montre. Hors démonstration : rien n'est gardé, rien n'est montré.
# Exclus : l'alerte de la liste de surveillance (jamais gardée). Montré à son seul destinataire : l'export programmé (il
# porte un lien de téléchargement personnel). Supprimé avec la ligne (rétention, avec la visite) et à l'effacement d'une
# personne (RGPD-04, DataSubject#erase!, visites partagées comprises).
module DemoMail
  EXCLUDED = %w[security_mailer.watchlist_alert].freeze
  RECIPIENT_ONLY = %w[admin_mailer.scheduled_export].freeze
  MAX_TEXT = 20_000
  MAX_BLOCKS = 200
  # Présentation « comme reçu » (lot fix2, contrôle d'Axionyx sur la démo d47b31f8) : la partie HTML est ramenée à une
  # liste FERMÉE de blocs (paragraphes de texte, liens par leur libellé, images par leur texte alternatif, retours à la
  # ligne), jamais du HTML : la vue Vue la reconstruit sans v-html (CSP stricte respectée, aucun script ni style repris).
  # Liens : montrés par leur libellé, jamais l'URL. Retour d'Axionyx (28/11 19h37) : ce sont les liens PERSONNELS du
  # visiteur (jetons signés : annuler, signer, choisir les SMS…) ; depuis l'administration ils ne s'ouvrent jamais (on agirait
  # à sa place). L'adresse n'est donc ni gardée ni renvoyée : un lien devient { label, link: true } ; toute URL d'un texte
  # devient LINK_MARK (« un lien » côté Vue, non navigable).
  URL_RE = %r{https?://[^\s<>"']+}i
  LINK_MARK = "[[lien]]"
  BLOCK_TAGS = %w[p div h1 h2 h3 h4 li tr blockquote section table ul ol].freeze

  module_function

  def capture?(notification)
    Seuil::Demo.enabled? && notification.channel == "email" && !EXCLUDED.include?(notification.template)
  end

  # Contenu tel que remis : objet, texte (partie texte, sinon HTML ramené au texte), pièces jointes (nom, type).
  def dump(mail)
    JSON.generate(subject: mail.subject.to_s.gsub(URL_RE, LINK_MARK), text: text_of(mail).gsub(URL_RE, LINK_MARK).first(MAX_TEXT), blocks: blocks_of(mail),
                  attachments: mail.attachments.map { |a| { filename: a.filename.to_s, type: a.mime_type.to_s } })
  end

  def text_of(mail)
    return mail.text_part.decoded.to_s if mail.text_part
    return Rails::HTML5::FullSanitizer.new.sanitize(mail.html_part.decoded.to_s).squeeze("\n") if mail.html_part

    mail.body.decoded.to_s
  end

  def blocks_of(mail)
    return [] unless mail.html_part || mail.mime_type == "text/html"

    html = (mail.html_part || mail).decoded.to_s
    blocks = []
    walk_blocks(Nokogiri::HTML5.fragment(html), blocks)
    blocks.reject { |b| b[:parts].all? { |part| part[:br] || (part.key?(:text) && part[:text].strip.empty?) } }.first(MAX_BLOCKS)
  end

  def walk_blocks(node, blocks)
    current = nil
    node.children.each do |child|
      next if child.comment? || %w[style script head title].include?(child.name)

      if child.element? && BLOCK_TAGS.include?(child.name)
        current = nil
        if child.element_children.any? { |c| BLOCK_TAGS.include?(c.name) }
          walk_blocks(child, blocks)
        else
          blocks << { parts: inline_parts(child) }
        end
      else
        current ||= { parts: [] }.tap { |b| blocks << b }
        current[:parts].concat(inline_parts(child, self_node: true))
      end
    end
  end

  def inline_parts(node, self_node: false)
    nodes = self_node ? [ node ] : node.children
    nodes.flat_map do |child|
      if child.text?
        text = child.text.gsub(/\s+/, " ").gsub(URL_RE, LINK_MARK)
        text.empty? ? [] : [ { text: text } ]
      elsif !child.element? || %w[style script].include?(child.name)
        []
      elsif child.name == "br"
        [ { br: true } ]
      elsif child.name == "img"
        [ { alt: child["alt"].to_s.strip.presence || "image" } ]
      elsif child.name == "a"
        label = child.text.gsub(/\s+/, " ").strip
        label = LINK_MARK if label.empty? || label.match?(URL_RE)
        [ { label: label, link: true } ]
      else
        inline_parts(child)
      end
    end
  end

  # Aperçu pour « Envois » : démonstration, ligne e-mail avec contenu, gabarit permis pour ce lecteur.
  def preview(notification, user)
    return nil unless Seuil::Demo.enabled? && notification.channel == "email" && notification.demo_body.present?
    return nil if EXCLUDED.include?(notification.template)
    return nil if RECIPIENT_ONLY.include?(notification.template) && notification.recipient.to_s.strip.casecmp(user.email.to_s.strip) != 0

    data = JSON.parse(notification.demo_body)
    data.is_a?(Hash) ? scrub(data.slice("subject", "text", "blocks", "attachments")) : nil
  rescue JSON::ParserError
    nil
  end

  # Aucune adresse ne sort par l'API de l'aperçu, même d'une ligne gardée avant le retrait des adresses (lot fix2) :
  # liens réduits à leur libellé, URL des textes remplacées par LINK_MARK ; le texte brut n'est renvoyé que sans blocs.
  def scrub(data)
    blocks = Array(data["blocks"]).map do |block|
      { "parts" => Array(block["parts"]).map do |part|
        if part["href"] || part["link"]
          label = part["label"].to_s
          { "label" => label.empty? || label.match?(URL_RE) ? LINK_MARK : label, "link" => true }
        else
          part.slice("text", "alt", "br").transform_values { |v| v.is_a?(String) ? v.gsub(URL_RE, LINK_MARK) : v }
        end
      end }
    end
    result = { "subject" => data["subject"].to_s.gsub(URL_RE, LINK_MARK), "blocks" => blocks, "attachments" => Array(data["attachments"]) }
    result["text"] = data["text"].to_s.gsub(URL_RE, LINK_MARK) if blocks.empty?
    result
  end
end
