# frozen_string_literal: true

# Rapport de contraste WCAG 2.1 entre deux couleurs hexadécimales (#rrggbb), pour le thème du kiosque
# (ADM-06, CDC §7.5 : contraste AA ≥ 4,5:1). Même calcul côté Vue (app/frontend/lib/contrast.ts).
module ColorContrast
  HEX = /\A#[0-9a-f]{6}\z/i
  AA = 4.5

  WHITE = "#ffffff"
  BLACK = "#000000"

  module_function

  # Encre posée sur la couleur de l'entité par le kiosque et le lien visiteur (ADR-0027, lib/contrast.ts onColor) :
  # blanc ou noir, celui des deux qui contraste le plus (à égalité, le blanc).
  def ink(hex)
    ratio(hex, WHITE) >= ratio(hex, BLACK) ? WHITE : BLACK
  end

  # Contraste du texte réellement affiché sur cette couleur (refonte visuelle 27/11, point 22).
  def readable_ratio(hex) = ratio(hex, ink(hex))


  def ratio(foreground, background)
    l1, l2 = [ luminance(foreground), luminance(background) ].sort.reverse
    ((l1 + 0.05) / (l2 + 0.05)).round(2)
  end

  def luminance(hex)
    r, g, b = hex.delete("#").scan(/../).map { |c| channel(c.to_i(16) / 255.0) }
    (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
  end

  def channel(value)
    value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055)**2.4
  end

  # Carte du thème sombre RÉELLE du kiosque (--surface de backoffice.css, body.kiosk sombre) : le contraste se mesure
  # sur ce que voit le visiteur (Axionyx, 02/12 21h07 ; la maquette du Studio prend la même).
  DARK_CARD = "#2d3035"

  # Carte du thème clair de la tablette (surface par défaut).
  LIGHT_CARD = "#ffffff"
  # Bouton ou contour posé sur une carte : contraste d'un élément non textuel (WCAG 1.4.11).
  NON_TEXT = 3.0

  # Décisions d'Axionyx (02/12 20h12 et 20h31) : la couleur de marque n'est JAMAIS refusée, ni en clair ni en sombre.
  # Pour chaque usage qui l'exige, Seuil calcule la variante la plus proche (même teinte et saturation, luminosité HSL
  # déplacée au plus court) qui atteint le seuil sur ce fond ET garde un texte lisible posé dessus ; la couleur elle-même
  # est rendue telle quelle si elle convient déjà. nil seulement si aucune variante n'existe.
  def variant(hex, background:, min:)
    return nil unless hex.to_s.match?(HEX)

    hue, saturation, lightness = to_hsl(hex.downcase)
    (0..200).each do |step|
      [ lightness + (step / 200.0), lightness - (step / 200.0) ].uniq.each do |candidate_lightness|
        next unless (0.0..1.0).cover?(candidate_lightness)

        candidate = from_hsl(hue, saturation, candidate_lightness)
        return candidate if variant_ok?(candidate, background: background, min: min)
      end
    end
    nil
  end

  def variant_ok?(hex, background:, min:)
    hex.to_s.match?(HEX) && ratio(hex, background) >= min && readable_ratio(hex) >= AA
  end

  # Thème sombre : la couleur sert de bouton principal plein sur la carte sombre (AA exigé par la décision du 20h12).
  def dark_variant(hex, background: DARK_CARD) = variant(hex, background: background, min: AA)
  def dark_ok?(hex, background: DARK_CARD) = variant_ok?(hex, background: background, min: AA)

  # Thème clair : bouton sur la carte claire (≥ 3:1). #ffd100, #f2a900, #ff8200… restent la couleur de marque ;
  # seule la variante sert là où le contraste l'exige.
  def light_variant(hex, background: LIGHT_CARD) = variant(hex, background: background, min: NON_TEXT)
  def light_ok?(hex, background: LIGHT_CARD) = variant_ok?(hex, background: background, min: NON_TEXT)

  def to_hsl(hex)
    r, g, b = hex.delete("#").scan(/../).map { |c| c.to_i(16) / 255.0 }
    max, min = [ r, g, b ].max, [ r, g, b ].min
    lightness = (max + min) / 2.0
    return [ 0.0, 0.0, lightness ] if max == min

    delta = max - min
    saturation = lightness > 0.5 ? delta / (2.0 - max - min) : delta / (max + min)
    hue = case max
    when r then ((g - b) / delta) + (g < b ? 6 : 0)
    when g then ((b - r) / delta) + 2
    else ((r - g) / delta) + 4
    end
    [ hue / 6.0, saturation, lightness ]
  end

  def from_hsl(hue, saturation, lightness)
    q = lightness < 0.5 ? lightness * (1 + saturation) : lightness + saturation - (lightness * saturation)
    p = (2 * lightness) - q
    channels = [ hue + (1 / 3.0), hue, hue - (1 / 3.0) ].map do |t|
      t += 1 if t.negative?
      t -= 1 if t > 1
      value = if t < 1 / 6.0 then p + ((q - p) * 6 * t)
      elsif t < 1 / 2.0 then q
      elsif t < 2 / 3.0 then p + ((q - p) * ((2 / 3.0) - t) * 6)
      else p
      end
      saturation.zero? ? lightness : value
    end
    format("#%02x%02x%02x", *channels.map { |c| (c * 255).round.clamp(0, 255) })
  end
end
