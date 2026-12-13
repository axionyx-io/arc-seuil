# frozen_string_literal: true

module App
  # Propositions « Corrections du visiteur » (point 2 de la fiche V2) : ce qu'une personne déjà venue a corrigé à la borne
  # sur la fiche qui lui a été montrée. La borne n'écrit jamais la fiche ; ici, qui peut la modifier (VisitorCorrectionPolicy)
  # voit avant → après, « Appliquer à la fiche » (VisitorCorrectionApply) ou « Ignorer » ; la ligne est effacée dans les
  # deux cas, le journal garde les clés, jamais les valeurs. Le téléphone n'est montré et appliqué qu'avec phone?.
  class VisitorCorrectionsController < BaseController
    after_action :verify_policy_scoped, only: :index

    def index
      authorize VisitorCorrection
      corrections = policy_scope(VisitorCorrection).includes(:visitor, check_in: :site).order(:created_at).limit(200)
      corrections = corrections.where(visitor: policy_scope(Visitor).find_by_public_id!(params[:visitor])) if params[:visitor].present?
      render json: { corrections: corrections.map { |c| correction_json(c) } }
    end

    def apply
      correction = find_correction
      authorize correction, :apply?
      result = VisitorCorrectionApply.new(correction, phone_allowed: policy(correction).phone?).call
      render json: { visitor: { public_id: result.visitor.public_id }, fields: result.fields, reattached: result.reattached,
                     duplicate: result.duplicate, email_changed: result.email_changed }
    rescue VisitorCorrectionApply::Conflict => e
      render json: { error: e.message, message: t("app.visitor_corrections.conflict.#{e.message}") }, status: :conflict
    rescue WatchlistCheck::UncheckableName
      render json: { error: "uncheckable", message: t("app.visitor_corrections.uncheckable") }, status: :unprocessable_content
    end

    def ignore
      correction = find_correction
      authorize correction, :ignore?
      VisitorCorrection.transaction do
        correction.destroy!
        Seuil::Audit.record("visitor.correction_ignored", subject: correction.visitor,
                                                          after: { "correction" => correction.public_id, "fields" => correction.keys })
      end
      head :no_content
    end

    private

    def find_correction = policy_scope(VisitorCorrection).find_by_public_id!(params[:id])

    def correction_json(correction)
      phone = policy(correction).phone?
      visitor = correction.visitor
      zone = correction.check_in.site.zone
      { public_id: correction.public_id, created_at: correction.created_at.in_time_zone(zone).iso8601,
        visitor: { public_id: visitor.public_id, name: visitor.full_name },
        changes: correction.proposed_changes.filter_map do |key, (before, after)|
          row = key == "phone" && !phone ? { key: key, before: masked(before), after: masked(after), masked: true } : { key: key, before: before, after: after }
          row.merge(correction.line_status(key, phone_allowed: phone))
        end }
    end

    def masked(number) = SmsConsent.masked(number, current_tenant)
  end
end
