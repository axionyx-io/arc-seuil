# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : KIO-02 (FR, DE, EN), NOT-01 (e-mails), CDC §7.5 (langues). (ordre
# d'Axionyx du 28/11, lot C) : en anglais, les dates écrites par le serveur (e-mails, PDF, aperçu des modèles d'e-mail,
# export de présence) suivaient le format américain de rails-i18n (« November 27, 2026 », « 2026-11-27 »).
# L'interface vise la Suisse et l'Europe : anglais britannique, jour avant mois, 24 h, comme le navigateur (en-GB).
RSpec.describe "Formats de date du serveur" do
  let(:time) { Time.utc(2026, 11, 27, 20, 30).in_time_zone("Europe/Zurich") }

  it "écrit l'anglais au format britannique : jour avant mois, 24 h" do
    I18n.with_locale(:en) do
      expect(I18n.l(time.to_date, format: :long)).to eq("27 November 2026")
      expect(I18n.l(time.to_date)).to eq("27/11/2026")
      expect(I18n.l(time, format: :long)).to eq("27 November 2026 21:30")
      expect(I18n.l(time, format: :short)).to eq("27 Nov 21:30")
    end
  end

  it "laisse le français et l'allemand dans leur forme (jour avant mois)" do
    I18n.with_locale(:fr) { expect(I18n.l(time.to_date, format: :long)).to eq("27 novembre 2026") }
    I18n.with_locale(:de) { expect(I18n.l(time.to_date, format: :long)).to eq("27. November 2026") }
  end

  it "n'écrit jamais le mois avant le jour ni d'heure sur 12 h, dans aucune langue" do
    I18n.available_locales.each do |locale|
      I18n.with_locale(locale) do
        months = (I18n.t("date.month_names")[11..11] + I18n.t("date.abbr_month_names")[11..11]).map { |m| m.delete(".") }
        %i[default long short].each do |format|
          [ I18n.l(time, format: format), I18n.l(time.to_date, format: format) ].each do |text|
            month_at = months.filter_map { |m| text.index(m) }.min || text.index("11")
            expect(text.index("27")).to be < month_at, "#{locale}/#{format} : #{text}"
            expect(text).not_to match(/\b(AM|PM|am|pm)\b/), "#{locale}/#{format} : #{text}"
          end
        end
      end
    end
  end
end
