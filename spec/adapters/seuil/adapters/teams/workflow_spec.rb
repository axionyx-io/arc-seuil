# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : INT-10 (notification Teams par le flux « Workflows » du client ; contrat config/teams_contract.yml
# à vérifier sur un tenant Microsoft 365 de test : prouvé ici contre des réponses figées, WebMock).
RSpec.describe Seuil::Adapters::Teams::Workflow do
  let(:url) { "https://prod-01.westeurope.logic.azure.com:443/workflows/abc/triggers/manual/paths/invoke?api-version=2016-06-01&sig=SECRET" }
  let(:adapter) { described_class.new(config: { workflow_url: url, timeout: 5 }) }

  before { stub_request(:post, url).to_return(status: 202, headers: { "x-ms-workflow-run-id" => "run-42" }) }

  it_behaves_like "un adaptateur Teams"

  it "poste au déclencheur la carte adaptative et le destinataire du contrat" do
    ref = adapter.post(recipient: "d.favre@acme.example", text: "Marie Curie vient de s'enregistrer.")
    expect(ref.id).to eq("run-42")
    expect(a_request(:post, url).with { |req|
      body = JSON.parse(req.body)
      body["recipient"] == "d.favre@acme.example" && body["type"] == "message" &&
        body.dig("attachments", 0, "contentType") == "application/vnd.microsoft.card.adaptive" &&
        body.dig("attachments", 0, "content", "body", 0, "text") == "Marie Curie vient de s'enregistrer."
    }).to have_been_made
  end

  it "reprend une panne, refuse une redirection ou un refus, et ne journalise ni l'URL, ni le destinataire, ni le texte" do
    stub_request(:post, url).to_return(status: 503)
    expect { adapter.post(recipient: "d.favre@acme.example", text: "x") }.to raise_error(Seuil::Adapters::Teams::Base::Unavailable)
    stub_request(:post, url).to_return(status: 302, headers: { "Location" => "https://ailleurs.example" })
    expect { adapter.post(recipient: "d.favre@acme.example", text: "x") }.to raise_error(Seuil::Adapters::Teams::Base::Error, /redirection/)
    stub_request(:post, url).to_return(status: 400)
    expect { adapter.post(recipient: "d.favre@acme.example", text: "x") }.to raise_error(Seuil::Adapters::Teams::Base::Error) { |e|
      expect(e).not_to be_a(Seuil::Adapters::Teams::Base::Unavailable)
    }
    stub_request(:post, url).to_return(status: 202)
    logged = []
    allow(Rails.logger).to receive(:info) { |line| logged << line }
    adapter.post(recipient: "d.favre@acme.example", text: "Marie Curie")
    expect(logged.join).to include("teams.call", "202")
    expect(logged.join).not_to include("SECRET", "d.favre", "Curie")
  end

  it "se dit « contrat NON vérifié », exige HTTPS et un hôte de flux Microsoft (pas de requête vers un hôte quelconque)" do
    expect([ adapter.mode, adapter.label ]).to eq([ "unverified", "workflow-unverified" ])
    expect { described_class.new(config: { workflow_url: url.sub("https", "http") }) }.to raise_error(ArgumentError, /HTTPS/)
    expect { described_class.new(config: { workflow_url: "https://intranet.acme.example/hook" }) }.to raise_error(ArgumentError, /Microsoft/)
    expect { described_class.new(config: { workflow_url: "https://logic.azure.com.evil.example/x" }) }.to raise_error(ArgumentError, /Microsoft/)
    expect { described_class.new(config: { workflow_url: "" }) }.to raise_error(ArgumentError, /workflow_url/)
    expect(described_class.new(config: { workflow_url: "https://x1.environment.api.powerplatform.com/powerautomate/automations/direct/workflows/1" })).to be_a(described_class)
  end
end
