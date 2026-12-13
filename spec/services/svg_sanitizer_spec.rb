# frozen_string_literal: true

require "rails_helper"

# Plan du lot 1 §4.5 : un SVG piégé est stocké sans sa charge.
RSpec.describe SvgSanitizer do
  let(:trapped) do
    <<~SVG
      <?xml version="1.0"?>
      <svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 10 10" onload="alert(1)">
        <script>alert(document.cookie)</script>
        <foreignObject><iframe src="https://evil.example"></iframe></foreignObject>
        <image href="https://evil.example/pixel.png"/>
        <a href="javascript:alert(2)"><rect width="10" height="10"/></a>
        <linearGradient id="g"><stop offset="0" stop-color="#1f4e79"/></linearGradient>
        <rect width="10" height="10" fill="url(#g)" onclick="alert(3)" style="fill:url(https://evil.example/x)"/>
        <use xlink:href="https://evil.example/sprite.svg#a"/>
        <use href="#g"/>
        <animate attributeName="href" to="javascript:alert(4)"/>
        <set attributeName="onclick" to="alert(5)"/>
        <path d="M0 0L10 10" fill="#000"/>
      </svg>
    SVG
  end

  it "retire scripts, objets étrangers, images, liens, animations, gestionnaires et URL sortantes" do
    clean = described_class.call(trapped)
    %w[script foreignObject iframe <image <a animate <set onload onclick javascript: evil.example].each do |payload|
      expect(clean).not_to include(payload), "reste : #{payload}"
    end
    expect(clean).to include('fill="url(#g)"').and include('<path d="M0 0L10 10"').and include('<use href="#g"/>')
  end

  it "refuse ce qui n'est pas un SVG bien formé" do
    expect(described_class.call("<html><body>x</body></html>")).to be_nil
    expect(described_class.call("<svg><g></svg>")).to be_nil
    expect(described_class.call("")).to be_nil
  end

  it "n'étend aucune entité externe (XXE)" do
    xxe = %(<?xml version="1.0"?><!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/passwd">]><svg xmlns="http://www.w3.org/2000/svg"><text>&x;</text></svg>)
    clean = described_class.call(xxe).to_s
    expect(clean).not_to include("root:")
    expect(clean).not_to include("DOCTYPE")
  end

  it "retire l'attribut style et refuse les SVG géants ou à <use> multipliés (relecture b03)" do
    styled = described_class.call(%(<svg xmlns="http://www.w3.org/2000/svg"><rect style="fill:\\75 rl(x)" width="1"/></svg>))
    expect(styled).not_to include("style")
    huge = %(<svg xmlns="http://www.w3.org/2000/svg">#{'<g/>' * 2001}</svg>)
    expect(described_class.call(huge)).to be_nil
    uses = %(<svg xmlns="http://www.w3.org/2000/svg"><g id="a"/>#{'<use href="#a"/>' * 13}</svg>)
    expect(described_class.call(uses)).to be_nil
  end
end
