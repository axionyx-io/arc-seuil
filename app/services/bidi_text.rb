# frozen_string_literal: true

require "ffi"

# Écritures de droite à gauche (arabe, hébreu) dans les PDF (URG-05, URG-06 ; décision d'Axionyx du 16/11 19h02,
# « corriger ») : Prawn ne met pas en forme et n'ordonne pas, un nom arabe s'imprimait en lettres isolées, de gauche
# à droite. Les deux algorithmes viennent d'ICU (libicu, paquet Debian libicu72 installé dans base et dans l'image
# de production), appelé par la gem ffi déjà présente ; rien n'est réécrit ici :
# - mise en forme arabe, u_shapeArabic : lettres remplacées par leurs formes de présentation liées (initiale, médiane,
#   finale, ligature lam-alif), que DejaVu Sans dessine ;
# - ordre d'affichage, algorithme bidirectionnel Unicode (UAX #9) d'ubidi : ordre visuel, miroirs des parenthèses,
#   marques de contrôle retirées, diacritiques gardés après leur lettre.
# Un texte sans caractère de droite à gauche ressort tel quel, octet pour octet (latin, CJK, cyrillique, grec).
# Limite : le texte copié du PDF est l'ordre visuel en formes de présentation (normalisation NFKC et lecture à
# rebours pour retrouver le nom saisi).
module BidiText
  RTL = /[\p{Arabic}\p{Hebrew}\p{Syriac}\p{Thaana}\p{Nko}]/

  # Liaison minimale à ICU : six fonctions, noms suffixés par la version majeure de la bibliothèque (u_shapeArabic_72).
  # Chargée au premier appel, jamais au démarrage : sans libicu, l'application démarre et les PDF retombent sur les
  # lettres isolées (PdfFonts::Printable#line ; G5 Axionyx de de424dbe, MEDIUM : la liste d'urgence n'échoue jamais).
  module Icu
    extend FFI::Library

    SHAPE_LETTERS = 0x18 # U_SHAPE_LETTERS_SHAPE ; longueur variable (lam-alif) et texte en ordre logique : 0
    DEFAULT_LTR = 0xfe # UBIDI_DEFAULT_LTR : sens du paragraphe donné par sa première lettre, gauche à droite sinon
    KEEP_BASE_COMBINING = 1
    DO_MIRRORING = 2
    REMOVE_BIDI_CONTROLS = 8
    LOCK = Mutex.new

    def self.path = Dir.glob("/usr/lib/{,*-linux-gnu/}libicuuc.so.[0-9][0-9]").max

    def self.load!
      LOCK.synchronize do
        @loaded ||= begin
          library = path || raise(LoadError, "libicuuc introuvable (paquet libicu72)")
          version = library[/\.so\.(\d+)\z/, 1]
          ffi_lib library
          attach_function :u_shapeArabic, :"u_shapeArabic_#{version}", %i[pointer int32 pointer int32 uint32 pointer], :int32
          attach_function :ubidi_openSized, :"ubidi_openSized_#{version}", %i[int32 int32 pointer], :pointer
          attach_function :ubidi_setPara, :"ubidi_setPara_#{version}", %i[pointer pointer int32 uint8 pointer pointer], :void
          attach_function :ubidi_getParaLevel, :"ubidi_getParaLevel_#{version}", %i[pointer], :uint8
          attach_function :ubidi_writeReordered, :"ubidi_writeReordered_#{version}", %i[pointer pointer int32 uint16 pointer], :int32
          attach_function :ubidi_close, :"ubidi_close_#{version}", %i[pointer], :void
          true
        end
      end
    end
  end

  # Ligne visuelle : le texte tel que Prawn le dessine de gauche à droite.
  Line = Data.define(:text, :rtl) do
    alias_method :rtl?, :rtl
  end

  module_function

  def rtl?(text) = text.to_s.match?(RTL)

  # Lettres arabes en formes liées, toujours en ordre logique (la mise en forme précède l'ordre visuel).
  def shape(text)
    return text unless rtl?(text)

    Icu.load!
    source = utf16(text)
    target = FFI::MemoryPointer.new(:uint16, source.size / 2 + 8)
    length = icu { |status| Icu.u_shapeArabic(source, source.size / 2, target, source.size / 2 + 8, Icu::SHAPE_LETTERS, status) }
    target.read_bytes(length * 2).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8)
  end

  # Ordre visuel d'une ligne et sens de son paragraphe (premier caractère fort, gauche à droite par défaut).
  def visual(text)
    return Line.new(text, false) unless rtl?(text)

    Icu.load!
    source = utf16(text)
    units = source.size / 2
    bidi = icu { |status| Icu.ubidi_openSized(units, 0, status) }
    begin
      icu { |status| Icu.ubidi_setPara(bidi, source, units, Icu::DEFAULT_LTR, nil, status) }
      target = FFI::MemoryPointer.new(:uint16, units * 2 + 8)
      options = Icu::KEEP_BASE_COMBINING | Icu::DO_MIRRORING | Icu::REMOVE_BIDI_CONTROLS
      length = icu { |status| Icu.ubidi_writeReordered(bidi, target, units * 2 + 8, options, status) }
      Line.new(target.read_bytes(length * 2).force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8), Icu.ubidi_getParaLevel(bidi).odd?)
    ensure
      Icu.ubidi_close(bidi)
    end
  end

  def utf16(text)
    bytes = text.to_s.encode(Encoding::UTF_16LE)
    FFI::MemoryPointer.new(:uint8, bytes.bytesize).tap { |pointer| pointer.put_bytes(0, bytes) }
  end

  def icu
    status = FFI::MemoryPointer.new(:int32)
    result = yield(status)
    raise ArgumentError, "ICU : erreur #{status.read_int32}" if status.read_int32.positive?

    result
  end
end
