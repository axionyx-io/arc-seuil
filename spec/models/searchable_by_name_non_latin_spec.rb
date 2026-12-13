# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : SEC-02, VIS-10, KIO-04, RGPD-04. Lot du 11/12 (alerte revue de code 14h46, Axionyx 14h49) : un nom non
# latin donnait un nom normalisé VIDE (translittéré en « ? » puis effacé) : recherche, liste de surveillance et reprise
# de fiche aveugles. Pièges de la revue de code (14h49) : latin identique, casse grecque, NFD = NFC, marques gardées hors grec, CJK
# sans espace, garde du vide.
RSpec.describe SearchableByName do
  def normalize(*parts) = Visitor.normalize_name(*parts)
  def before_fix(text) = I18n.transliterate(text).downcase.gsub(/[^a-z0-9]+/, " ").squish

  it "garde les lettres non latines, en minuscule" do
    expect(normalize("Παπαδοπούλου", "Ελένη")).to eq("παπαδοπουλου ελενη")
    expect(normalize("Иванова", "Мария")).to eq("иванова мария")
    expect(normalize("حداد", "ليلى")).to eq("حداد ليلى")
    expect(normalize("शर्मा", "प्रिया")).to eq("शर्मा प्रिया") # voyelles et virama (marques) gardées
  end

  it "donne EXACTEMENT la valeur d'avant à tout caractère que l'ancienne règle translittérait (U+0020–U+024F, U+1E00–U+1EFF)" do
    chars = [ *0x20..0x24F, *0x1E00..0x1EFF ].map { |code| code.chr(Encoding::UTF_8) }.reject { |char| I18n.transliterate(char) == "?" }
    expect(chars.size).to be > 250 # 290 caractères translittérés par l'ancienne règle
    chars.each { |char| expect(normalize("a#{char}b")).to eq(before_fix("a#{char}b")), format("U+%04X", char.ord) }
    [ "Müller-Lüdenscheidt", "Ærøskøbing Œuvre", "Straße", "Łódź Ðorđe", "O'Brien Jr.", "d’Été 12" ].each do |text|
      expect(normalize(text)).to eq(before_fix(text)), text
    end
  end

  it "rend la même clé pour les graphies d'un même nom grec (majuscules, tonos, sigma final)" do
    expect(normalize("ΝΙΚΟΣ")).to eq(normalize("Νίκος")).and eq("νικοσ")
    expect(normalize("ΠΑΠΑΔΟΠΟΎΛΟΥ")).to eq(normalize("Παπαδοπούλου"))
  end

  it "rend la même clé en saisie composée ou décomposée (NFD = NFC), sans confondre й et и" do
    expect(normalize("Йёрг".unicode_normalize(:nfd))).to eq(normalize("Йёрг")).and eq("йерг")
    expect(normalize("Пётр")).to eq(normalize("Петр")) # ё = е
    expect(normalize("Й")).not_to eq(normalize("И"))
    expect(normalize("René")).to eq(normalize("René")).and eq("rene")
  end

  it "ramène pleine chasse et demi-chasse à la forme courante (revue de code 16h42)" do
    expect(normalize("Ｗａｎｇ")).to eq("wang")
    expect(normalize("ＳＭＩＴＨ")).to eq("smith")
    expect(normalize("ﾀﾅｶ")).to eq(normalize("タナカ"))
    expect(normalize("ｶﾞ")).to eq(normalize("ガ"))
  end

  it "donne leur lettre de base aux lettres latines que l'ancienne règle effaçait (Ỷ, ễ)" do
    expect(normalize("Ỷ")).to eq("y")
    expect(normalize("Nguyễn")).to eq("nguyen")
  end

  it "ne retire pas les marques hors du grec (kana ガ ≠ カ)" do
    expect(normalize("ガ")).not_to eq(normalize("カ"))
  end

  it "écrit un nom chinois sans espace : nom 王 et prénom 伟 = « 王伟 »" do
    expect(normalize("王", "伟")).to eq("王伟")
    expect(normalize("王 伟")).to eq(normalize("王伟"))
  end

  it "ne garde rien d'une saisie faite de ponctuation ou d'emoji" do
    [ "---", "★★★", "🙂🙂", " ’ . " ].each { |text| expect(normalize(text)).to eq(""), text }
  end

  context "with Acme" do
    around { |example| with_tenant(create(:tenant, :acme)) { example.run } }

    it "refuse un nom de famille sans lettre ni chiffre, mais pas une fiche anonymisée" do
      expect(build(:visitor, last_name: "★★★")).not_to be_valid
      expect(build(:watchlist_entry, last_name: "---")).not_to be_valid
      expect(build(:visitor, last_name: "—", anonymized_at: Time.current)).to be_valid
      [ "Ｗａｎｇ", "ＳＭＩＴＨ", "Ỷ", "ﾀﾅｶ" ].each { |name| expect(build(:visitor, last_name: name)).to be_valid, name }
    end

    it "ne rapproche jamais sur un nom vide : with_name, search, search_prefix, match_in, match_strong, matches" do
      create(:visitor, last_name: "Martin", company: "")
      create(:watchlist_entry, last_name: "Martin")
      [ "---", "🙂" ].each do |empty|
        expect(Visitor.with_name(empty)).to be_empty
        expect(Visitor.search(empty)).to be_empty
        expect(Visitor.search_prefix(empty).first).to be_empty
        expect(Visitor.match_in(Visitor.all, "last_name" => empty, "company" => "")).to be_nil
        expect(Visitor.match_strong("last_name" => empty, "email" => "a@exemple.example")).to be_nil
        expect(WatchlistEntry.matches(first_name: nil, last_name: empty)).to be_empty
      end
      expect(Visitor.search("").count).to eq(1) # aucune saisie : le carnet entier, comme avant
    end

    it "fait ÉCHOUER le contrôle de surveillance d'un nom sans lettre au lieu de le sauter" do
      expect { WatchlistCheck.matches(build(:visitor, first_name: "🙂", last_name: "---")) }.to raise_error(WatchlistCheck::UncheckableName)
    end

    it "détecte l'interdit « Nguyen » pour un visiteur « Nguyễn », et « Wang » pour « Ｗａｎｇ »" do
      create(:watchlist_entry, first_name: "Van", last_name: "Nguyen", kind: "banned")
      create(:watchlist_entry, first_name: "Li", last_name: "Wang", kind: "banned")
      expect(WatchlistCheck.matches(build(:visitor, first_name: "Văn", last_name: "Nguyễn")).map { |_, kind, _| kind }).to eq([ "strict" ])
      expect(WatchlistCheck.matches(build(:visitor, first_name: "Ｌｉ", last_name: "Ｗａｎｇ")).map { |_, kind, _| kind }).to eq([ "strict" ])
    end

    it "détecte un interdit chinois écrit avec ou sans espace" do
      create(:watchlist_entry, first_name: "伟", last_name: "王", kind: "banned")
      expect(WatchlistCheck.matches(build(:visitor, first_name: "伟", last_name: "王")).map { |_, kind, _| kind }).to eq([ "strict" ])
      expect(WatchlistCheck.matches(build(:visitor, first_name: "", last_name: "王伟")).map { |_, kind, _| kind }).to eq([ "strict" ])
    end
  end
end
