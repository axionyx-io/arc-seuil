# frozen_string_literal: true

# Identifiants de passerelle SMS propres à une entité (INT-12, CDC §3.2 l. 126 : envoi par le compte d'Axionyx par
# défaut, surcharge possible par entité). Chiffrés (encrypts) ; posés par la maintenance ou la console Cloud seulement.
class AddSmsGatewayCredentialsToTenants < ActiveRecord::Migration[8.1]
  def change
    add_column :tenants, :sms_gateway_credentials, :text
  end
end
