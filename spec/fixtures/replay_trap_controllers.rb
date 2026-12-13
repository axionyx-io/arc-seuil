# frozen_string_literal: true

# Contrôleurs PIÈGES de spec/requests/replay_get_exclusions_spec.rb (28/11) : chaque action
# « piégée » cache une écriture derrière une forme que l'analyse statique ne suivait pas (send, public_send à nom
# calculé, &:symbole, rappel hérité, rappel en bloc) ; l'action « propre » n'écrit rien. Jamais routés, chargés par la
# spec seulement.
module ReplayTrap
  class BaseController < ActionController::Base
    before_action :remember_reader!, only: :inherited_callback

    private

    def remember_reader!
      Visit.where(id: 0).update_all(updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  class ReadsController < BaseController
    before_action -> { Visit.where(id: 0).touch_all }, only: :block_callback

    def literal_send
      Visit.first&.send(:touch)
      head :ok
    end

    def computed_send
      Visit.first&.public_send(params[:verb].to_s)
      head :ok
    end

    def symbol_block
      Visit.where(id: 0).each(&:destroy!)
      head :ok
    end

    def inherited_callback = head(:ok)
    def block_callback = head(:ok)

    def clean
      Visit.where(id: 0).to_a
      head :ok
    end
  end
end
