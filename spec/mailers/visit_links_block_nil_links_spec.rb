# frozen_string_literal: true

require "rails_helper"

# Exigences couvertes : V2 point 15 (blocs obligatoires des e-mails), contrat des mailers du lot B §5 « liens nuls » et
# point R1 de la revue de code des mailers du lot 3 : en installation interne, l'annulation et la confidentialité n'ont pas de lien
# (nil) ; le bloc « visit_links » n'en rend alors aucun, ni vide ni cassé, en HTML comme en texte.
RSpec.describe "Bloc visit_links sans lien d'annulation ni de confidentialité", type: :mailer do
  %w[invitation updated reminder].each do |action|
    %w[html text].each do |format|
      it "#{action} (#{format}) : aucun lien vide, aucun libellé orphelin" do
        mailer = VisitorMailer.new
        { cancel_url: nil, privacy_url: nil, sign_url: nil, sms_url: nil, questionnaire_url: nil, intranet_names: nil }.each do |name, value|
          mailer.instance_variable_set(:"@#{name}", value)
        end
        out = I18n.with_locale(:fr) do
          mailer.render_to_string(partial: "visitor_mailer/blocks/#{action}_visit_links", formats: [ format.to_sym ], layout: false).to_s
        end
        expect(out).not_to include("<a")
        expect(out).not_to include(I18n.t("visitor_mailer.invitation.cancel_link", locale: :fr))
        expect(out).not_to include(I18n.t("visitor_mailer.invitation.cancel", locale: :fr))
        expect(out).not_to include(I18n.t("visitor_mailer.invitation.privacy", locale: :fr))
      end
    end
  end
end
