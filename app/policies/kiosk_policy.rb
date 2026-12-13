# frozen_string_literal: true

# Paramétrage des kiosques : administrateur seulement (§4.1, ADM-11).
class KioskPolicy < ApplicationPolicy
  def index? = can?(SETTINGS_MANAGE)
  def show? = index?
  def create? = index?
  def update? = index?
  def destroy? = index?
  def activation_code? = index?
  def revoke? = index?

  class Scope < Scope
    def resolve
      can?(SETTINGS_MANAGE) ? scope.where(site_id: context.tenant.sites.select(:id)) : scope.none
    end
  end
end
