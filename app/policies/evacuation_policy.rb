# frozen_string_literal: true

# Évacuation et appel nominal (§4.1) : admin, réception, sécurité ; liste d'urgence exportable par
# admin et sécurité.
class EvacuationPolicy < ApplicationPolicy
  def index? = can?(EVACUATION_MANAGE)
  def show? = index?
  def create? = index?
  def update? = index?
  def roll_call? = index?
  def export? = any?(EXPORT_ALL, EXPORT_EMERGENCY)
  # PDF de la liste d'urgence (URG-05, Q-L2-9) : qui conduit l'évacuation (evacuation.manage) l'imprime aussi.
  def emergency_pdf? = any?(EVACUATION_MANAGE, EXPORT_ALL, EXPORT_EMERGENCY)
end
