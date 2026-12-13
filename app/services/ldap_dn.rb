# frozen_string_literal: true

# Nom lisible d'un groupe de l'annuaire, côté serveur (export CSV du Journal, G5 finale d'Axionyx du 28/11, 22h49) :
# portage ligne à ligne de app/frontend/lib/ldapDn.ts (groupName) — valeur du PREMIER RDN d'un nom distinctif
# (« cn=Accueil\2C Lausanne,ou=groups,dc=… » → « Accueil, Lausanne »), échappements RFC 4514 décodés. Affichage
# seulement : le DN enregistré n'est jamais transformé. Ce qui n'est pas un DN, un nom vide ou une valeur BER (« #04… »)
# est rendu tel quel.
module LdapDn
  HEX = /\A\h{2}\z/
  TYPE = /\A[A-Za-z][A-Za-z0-9-]*\z|\A\d+(\.\d+)*\z/

  module_function

  def group_name(dn)
    raw = dn.to_s
    eq = raw.index("=")
    return raw if eq.nil? || eq.zero?
    return raw unless raw[0...eq].strip.match?(TYPE)

    rest = raw[(eq + 1)..].sub(/\A\s+/, "")
    return raw if rest.start_with?("#")

    text = +""
    bytes = []
    trailing = +""
    flush = lambda do
      text << bytes.pack("C*").force_encoding("UTF-8").scrub unless bytes.empty?
      bytes.clear
    end
    i = 0
    while i < rest.length
      ch = rest[i]
      if ch == "\\" && i + 1 < rest.length
        pair = rest[i + 1, 2]
        if pair.match?(HEX)
          text << trailing
          trailing = +""
          bytes << pair.to_i(16)
          i += 3
          next
        end
        flush.call
        text << trailing << rest[i + 1]
        trailing = +""
        i += 2
        next
      end
      break if [ ",", "+", ";" ].include?(ch)

      flush.call
      if ch == " "
        trailing << ch
      else
        text << trailing << ch
        trailing = +""
      end
      i += 1
    end
    flush.call
    text = text[1...-1] if text.length >= 2 && text.start_with?('"') && text.end_with?('"') && !rest.start_with?('\\"')
    text.empty? ? raw : text
  end

  # Valeur au format d'un nom distinctif (« cn=…,ou=…,dc=… ») : ce que l'export et l'API ne montrent jamais brut.
  def dn?(value)
    value.is_a?(String) && value.match?(/\A\s*[A-Za-z][A-Za-z0-9-]*=[^,]+(?:,\s*[A-Za-z][A-Za-z0-9-]*=[^,]+)+\z/)
  end
end
