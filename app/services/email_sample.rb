# frozen_string_literal: true

# Aperçu VRAI d'un e-mail personnalisé (G10, contrôle du 02/12 18h15) : les blocs obligatoires (QR, détails du rendez-vous,
# liens, accès Wi-Fi…) sont rendus par les MÊMES partiels que l'e-mail envoyé, sur des données d'exemple créées dans une
# transaction ANNULÉE (rien n'est gardé) et sous Current.preview (aucun job ne part, file Solid Queue comprise). Images
# jointes (QR) inlinées en data: (CSP img-src) ; noms d'exemple génériques, jamais une donnée réelle de l'entité.
class EmailSample
  VISITOR = { first_name: "Camille", last_name: "Exempla", email: "camille.exempla@example.com", company: "Globex SA" }.freeze

  def self.blocks(template, tenant:, user:, locale:)
    new(template, tenant: tenant, user: user, locale: locale).blocks
  end

  # Objet PAR DÉFAUT réel (geste réel du 02/12, E-M2) : celui que le mailer écrit quand l'entité n'a pas d'objet
  # personnalisé, sur les données d'exemple ; nil si l'exemple échoue.
  def self.default_subject(template, tenant:, user:, locale:)
    new(template, tenant: tenant, user: user, locale: locale).render[:default_subject]
  end

  def initialize(template, tenant:, user:, locale:)
    @mailer_name, @action = template.to_s.split(".")
    @tenant = tenant
    @user = user
    @locale = locale.to_s
  end

  # { "visit_details" => "<p>…</p>", … } : HTML de chaque bloc obligatoire du gabarit, ou {} si l'exemple échoue.
  def blocks
    return {} if EmailTemplate.blocks_for("#{@mailer_name}.#{@action}").empty?

    render[:blocks]
  end

  # { blocks: { kind => html }, default_subject: "…" }, rendus dans la même transaction annulée.
  def render
    kinds = EmailTemplate.blocks_for("#{@mailer_name}.#{@action}")
    result = {}
    subject = nil
    previous = Current.preview
    Current.preview = true
    ActiveRecord::Base.transaction(requires_new: true) do
      I18n.with_locale(@locale) do
        # Objet personnalisé effacé dans la transaction annulée : le mailer écrit son objet par défaut.
        EmailTemplate.where(template: "#{@mailer_name}.#{@action}", locale: @locale).update_all(subject: nil) # rubocop:disable Rails/SkipsModelValidations -- annulé avec la transaction
        mailer = @mailer_name.camelize.constantize.new
        mailer.params = params
        mailer.process(@action)
        message = mailer.message
        subject = message.subject
        images = inline_images(message)
        kinds.each do |kind|
          html = mailer.render_to_string(partial: "#{@mailer_name}/blocks/#{@action}_#{kind}", formats: [ :html ], layout: false)
          result[kind] = images.reduce(html.to_s) { |out, (cid, uri)| out.gsub("cid:#{cid}", uri) }
        end
      end
      raise ActiveRecord::Rollback
    end
    { blocks: result, default_subject: subject }
  rescue StandardError => e
    Rails.logger.warn("EmailSample #{@mailer_name}.#{@action} : #{e.class}") # jamais le message (données d'exemple)
    { blocks: {}, default_subject: nil }
  ensure
    Current.preview = previous
  end

  private

  def inline_images(message)
    message.attachments.select { |a| a.mime_type.start_with?("image/") && a.content_id }.to_h do |a|
      [ a.content_id.delete("<>"), "data:#{a.mime_type};base64,#{Base64.strict_encode64(a.decoded)}" ]
    end
  end

  def site = @site ||= @tenant.sites.order(:id).first
  def visitor = @visitor ||= Visitor.create!(VISITOR)
  def visit = @visit ||= Visit.create!(site: site, host_user: @user, visitor_type: VisitorType.order(:id).first, scheduled_at: 1.day.from_now.change(hour: 10), status: "expected")
  def participation = @participation ||= VisitVisitor.create!(visit: visit, visitor: visitor)

  def check_in
    @check_in ||= begin
      participation
      CheckIn.create!(visit: visit, visitor: visitor, site: site, arrived_at: Time.current)
    end
  end

  def params
    case "#{@mailer_name}.#{@action}"
    when /\Avisitor_mailer\.wifi\z/ then { wifi_credential: WifiCredential.create!(check_in: check_in, ssid: "Acme-Guest", username: "invite-exemple", password: "exemple-phrase", delivery: "email", adapter: "fake", valid_from: Time.current, valid_until: 8.hours.from_now) }
    when /\Avisitor_mailer\./, "host_mailer.visitor_cancelled" then { visit_visitor: participation }
    when "host_mailer.visitor_arrived", "host_mailer.visitor_overstay" then { check_in: check_in }
    when /\Ahost_mailer\./ then participation && { visit: visit }
    when /\Aparcel_mailer\./ then { parcel: Parcel.create!(site: site, recipient_user: @user, carrier: "Poste", received_at: Time.current) }
    when "reception_mailer.auto_departures"
      site.update!(auto_checkout_at: "20:00") if site.auto_checkout_at.blank?
      { tenant: @tenant, site: site, count: 3, day: Date.current.iso8601 }
    when "security_mailer.watchlist_alert" then { tenant: @tenant, count: 1, banned: false }
    when "admin_mailer.scheduled_export" then { scheduled_export: ScheduledExport.create!(user: @user, frequency: ScheduledExport::FREQUENCIES.first), from: 7.days.ago.to_date.iso8601, to: Date.current.iso8601 }
    when "admin_mailer.directory_sync_aborted" then { tenant: @tenant, deactivations: 3, active: 10 }
    when "admin_mailer.sso_changed" then { tenant: @tenant, change: "domain_added", domain: "acme.example", at: Time.current.iso8601 }
    when "admin_mailer.two_factor_suspended" then { tenant: @tenant, login: "a.martin", at: Time.current.iso8601, minutes: 15 }
    when /\Aadmin_mailer\./ then { tenant: @tenant, login: "a.martin", at: Time.current.iso8601 }
    else {}
    end
  end
end
