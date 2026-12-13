# frozen_string_literal: true

require "rails_helper"

RSpec.describe SiteSettings do
  it "a des valeurs par défaut sûres : tous les hôtes, aucun texte, pas de site par défaut" do
    settings = described_class.load(nil)
    expect(settings.to_h).to eq("default_site" => false, "hosts_mode" => "all", "host_logins" => [], "texts" => {}, "texts_doc" => {}, "colors" => {}, "policy_kinds" => %w[internal safety privacy],
                                "shared_registry" => false, "shared_watchlist" => false, "access_control" => false, "badge_margin_min" => 30,
                                "default_access_profile" => nil, "wifi_enabled" => false, "expected_only" => false,
                                "reminder_enabled" => true, "reminder_at" => "17:00",
                                "overstay_alert" => true, "overstay_margin_min" => 30, "parcel_reminder_hours" => 24, "reception_email" => nil, "employee_presence" => false, "label_width_mm" => 62,
                                "label_height_mm" => 100)
    expect(settings.host_allowed?("qui.que.ce.soit")).to be(true)
  end

  it "ignore les clés inconnues du JSON et normalise logins et textes" do
    settings = described_class.load("pirate" => 1, "host_logins" => [ " A.Martin ", "a.martin", "" ], "hosts_mode" => "list",
                                    "texts" => { "waiting_area" => { "fr" => " Hall ", "it" => "Atrio", "de" => "" } })
    expect(settings.to_h).to include("host_logins" => [ "a.martin" ], "texts" => { "waiting_area" => { "fr" => "Hall" } })
    expect(settings.host_allowed?("A.MARTIN")).to be(true)
    expect(settings.host_allowed?("d.favre")).to be(false)
  end

  it "rend le texte dans la langue demandée, sinon en français" do
    settings = described_class.load("texts" => { "instructions" => { "fr" => "Badge visible", "de" => "Badge sichtbar" } })
    expect(settings.text(:instructions, :de)).to eq("Badge sichtbar")
    expect(settings.text(:instructions, :en)).to eq("Badge visible")
    expect(settings.text(:waiting_area, :fr)).to be_nil
  end

  it "valide le mode d'hôtes, les logins, les clés de texte et leur longueur" do
    expect(described_class.load("hosts_mode" => "some")).not_to be_valid
    expect(described_class.load("hosts_mode" => "list", "host_logins" => [])).not_to be_valid
    expect(described_class.load("host_logins" => "a.martin")).not_to be_valid
    expect(described_class.load("host_logins" => [ "a martin; drop" ])).not_to be_valid
    expect(described_class.load("texts" => { "slogan" => { "fr" => "x" } })).not_to be_valid
    expect(described_class.load("texts" => { "instructions" => { "fr" => "x" * 501 } })).not_to be_valid
    expect(described_class.load("texts" => "texte")).not_to be_valid
  end

  it "fusionne des changements partiels sans perdre les autres réglages" do
    settings = described_class.load("hosts_mode" => "list", "host_logins" => [ "a.martin" ]).merge("default_site" => "1")
    expect(settings.to_h).to include("default_site" => true, "hosts_mode" => "list", "host_logins" => [ "a.martin" ])
  end
end
