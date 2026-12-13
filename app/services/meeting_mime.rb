# frozen_string_literal: true

# Invitation reçue comme un VRAI rendez-vous (VIS-03, VIS-08, INT-07, V2-6 Axionyx 02/12 : « il faut que ce soit
# directement un rendez-vous ») : le message est recomposé comme le font Outlook et Exchange pour une demande de réunion,
# au lieu d'un e-mail portant un fichier .ics joint :
#
#   multipart/mixed
#     multipart/alternative
#       text/plain                      (le texte de l'e-mail)
#       multipart/related               (le HTML et ses images en ligne, QR d'arrivée en cid:)
#         text/html
#         image/png (inline)
#       text/calendar; method=REQUEST|CANCEL; charset=UTF-8   (EN LIGNE, jamais une pièce jointe)
#     pièces jointes (plans, règlements à lire, documentation de sécurité)
#
# La partie calendrier n'est jamais marquée « attachment » : les adaptateurs SMTP et Microsoft 365 (MIME brut par Graph
# sendMail) la transmettent telle quelle, et le repli au-delà de 4 Mo de Microsoft 365 ne retire que les pièces jointes.
module MeetingMime
  module_function

  # `message` : Mail::Message déjà rendu par ActionMailer (parties texte et HTML, pièces jointes) ; `ics` : calendrier
  # iTIP ; `method` : « REQUEST » ou « CANCEL ».
  def apply!(message, ics, method)
    text = message.text_part
    html = message.html_part
    inline = message.attachments.select(&:inline?)
    files = message.attachments.reject(&:inline?)

    alternative = Mail::Part.new(content_type: "multipart/alternative")
    alternative.add_part(text) if text
    if html && inline.any?
      related = Mail::Part.new(content_type: "multipart/related")
      related.add_part(html)
      inline.each { |part| related.add_part(part) }
      alternative.add_part(related)
    elsif html
      alternative.add_part(html)
    end
    alternative.add_part(calendar_part(ics, method))

    message.body = nil
    message.content_type = "multipart/mixed"
    message.add_part(alternative)
    files.each { |part| message.add_part(part) }
    message
  end

  def calendar_part(ics, method)
    Mail::Part.new do
      content_type "text/calendar; method=#{method}; charset=UTF-8"
      body ics
    end
  end

  # Partie text/calendar d'un message (spécifications, aperçu « Envois ») : la première, où qu'elle soit.
  def calendar(message)
    message.all_parts.find { |part| part.mime_type == "text/calendar" }
  end
end
