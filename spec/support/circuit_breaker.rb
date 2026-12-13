# frozen_string_literal: true

# Le coupe-circuit garde son état en mémoire du processus : chaque exemple repart d'un circuit fermé.
RSpec.configure do |config|
  config.before { Seuil::CircuitBreaker.reset! }
end
