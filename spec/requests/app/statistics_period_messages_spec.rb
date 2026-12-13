# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : STA-03 (refonte visuelle 27/11, point 21 « zéro plantage », constat du robot
# de parcours) : une période personnalisée qui finit demain répondait 422 sans détail, et
# l'écran disait « Une erreur est survenue. ». Chaque période refusée dit maintenant pourquoi, dans la langue de l'écran.
RSpec.describe "Statistiques : période refusée expliquée (STA-03)", :midday, :roles do
  let(:acme) { create(:tenant, :acme) }

  before do
    map_groups!(acme)
    sign_in("b.keller")
  end

  def details = response.parsed_body["details"].to_a.join(" ")

  {
    "finit dans le futur" => [ 0, 1, "app.statistics.period_errors.future" ],
    "finit avant de commencer" => [ -2, -5, "app.statistics.period_errors.order" ],
    "dure plus de deux ans" => [ -800, 0, "app.statistics.period_errors.span" ]
  }.each do |label, (from, to, key)|
    it "refuse une période qui #{label}, en le disant (tableau et heures des intervenants)" do
      %w[/app/statistics /app/statistics/contractors].each do |path|
        get path, params: { from: (Date.current + from).iso8601, to: (Date.current + to).iso8601 }, as: :json
        expect(response).to have_http_status(:unprocessable_content), path
        expect(details).to eq(I18n.t(key)), path
      end
    end
  end

  it "refuse une date illisible en le disant" do
    get "/app/statistics", params: { from: "31/12", to: "hier" }, as: :json
    expect(details).to eq(I18n.t("app.statistics.period_errors.format"))
  end

  it "a chaque message en FR, DE et EN" do
    %w[future order span format].product(%w[fr de en]).each do |key, locale|
      expect(I18n.t("app.statistics.period_errors.#{key}", locale: locale, raise: true)).to be_present
    end
  end
end
