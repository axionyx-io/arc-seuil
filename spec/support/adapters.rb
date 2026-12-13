# frozen_string_literal: true

# Les adaptateurs simulés gardent leur état en mémoire du processus (émission et retrait dans des jobs distincts) :
# remis à zéro avant chaque exemple.
RSpec.configure do |config|
  config.before do
    Seuil::Adapters::AccessControl::Fake.reset!
    Seuil::Adapters::Teams::Fake.reset!
    Seuil::Adapters::Sms::Fake.reset!
    Seuil::Adapters::Mailbox::Fake.reset!
  end
end
