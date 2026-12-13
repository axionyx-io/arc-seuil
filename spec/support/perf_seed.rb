# frozen_string_literal: true

# Volume de données pour PERF-05 (100 000 visites par entité) : insertion en masse, champs chiffrés sérialisés par leur
# type Active Record (jamais du clair en base), sous la portée de l'entité. Sert aux specs :perf seulement.
module PerfSeed
  module_function

  def visits!(tenant:, site:, host:, visitor_type:, count:, days: 365)
    now = Time.current
    serialize = ->(model, attribute, value) { model.type_for_attribute(attribute).serialize(value) }
    visitors = Array.new([ count / 3, 1 ].max) do |i|
      first = "Prénom#{i}"
      last = "Nom#{i}"
      { tenant_id: tenant.id, public_id: SecureRandom.uuid_v7, first_name: serialize.(Visitor, :first_name, first),
        last_name: serialize.(Visitor, :last_name, last), company: serialize.(Visitor, :company, "Société #{i % 500}"),
        email: serialize.(Visitor, :email, "visiteur#{i}@exemple.ch"),
        name_normalized: serialize.(Visitor, :name_normalized, Visitor.normalize_name(last, first)),
        last_name_normalized: serialize.(Visitor, :last_name_normalized, Visitor.normalize_name(last)),
        company_normalized: serialize.(Visitor, :company_normalized, Visitor.normalize_name("Société #{i % 500}")),
        created_at: now, updated_at: now }
    end
    visitors.each_slice(5_000) { |slice| Visitor.insert_all(slice) } # rubocop:disable Rails/SkipsModelValidations
    visitor_ids = Visitor.order(:id).last(visitors.size).map(&:id)
    count.times.each_slice(5_000) do |slice|
      visits = slice.map do |i|
        at = now - (i % days).days - (i % 9).hours
        { tenant_id: tenant.id, public_id: SecureRandom.uuid_v7, site_id: site.id, host_user_id: host.id, visitor_type_id: visitor_type.id,
          scheduled_at: at, duration_min: 60, status: at < now ? "left" : "expected", participants_count: 1, created_by_id: host.id,
          created_at: now, updated_at: now }
      end
      Visit.insert_all(visits) # rubocop:disable Rails/SkipsModelValidations
      ids = Visit.where(public_id: visits.map { |v| v[:public_id] }).pluck(:public_id, :id, :scheduled_at)
      VisitVisitor.insert_all(ids.each_with_index.map do |(_, id, _), j| # rubocop:disable Rails/SkipsModelValidations
        { tenant_id: tenant.id, public_id: SecureRandom.uuid_v7, visit_id: id, visitor_id: visitor_ids[(slice.first + j) % visitor_ids.size],
          status: "left", created_at: now, updated_at: now }
      end)
      CheckIn.insert_all(ids.each_with_index.filter_map do |(_, id, at), j| # rubocop:disable Rails/SkipsModelValidations
        next if at > now || j % 10 == 0

        { tenant_id: tenant.id, public_id: SecureRandom.uuid_v7, visit_id: id, visitor_id: visitor_ids[(slice.first + j) % visitor_ids.size],
          site_id: site.id, arrived_at: at, left_at: at + 1.hour, origin: "kiosk", created_at: now, updated_at: now }
      end)
    end
  end
end
