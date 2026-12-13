# frozen_string_literal: true

# Politique de base (ADR-0008) : tout est refusé par défaut ; chaque politique ouvre une action à
# partir des permissions fines de Seuil::Permissions détenues par le contexte (AuthContext).
class ApplicationPolicy
  include Seuil::Permissions

  attr_reader :context, :record

  def initialize(context, record)
    raise Pundit::NotAuthorizedError, "contexte absent" if context.nil?

    @context = context
    @record = record
  end

  def index? = false
  def show? = false
  def create? = false
  def new? = create?
  def update? = false
  def edit? = update?
  def destroy? = false

  delegate :can?, :any?, :user, :tenant, to: :context

  class Scope
    include Seuil::Permissions

    attr_reader :context, :scope

    def initialize(context, scope)
      @context = context
      @scope = scope
    end

    def resolve
      scope.none
    end

    delegate :can?, :user, to: :context
  end
end
