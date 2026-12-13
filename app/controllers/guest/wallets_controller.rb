# frozen_string_literal: true

module Guest
  # Pass visiteur (OPT-03) par lien signé de l'invitation (WalletPass.link_token, finalité :wallet, jusqu'à l'échéance
  # du QR d'arrivée) : `apple` sert le .pkpass signé, `google` redirige vers l'enregistrement Google Wallet. Lien
  # invalide, échu, visite annulée ou Wallet non configuré : 410 neutre, comme tout lien visiteur inconnu ou expiré
  # (matrice SECU-10 : aucun oracle). Jamais en cache ; aucune session.
  class WalletsController < ApplicationController
    before_action do
      response.headers["Referrer-Policy"] = "no-referrer"
      response.headers["Cache-Control"] = "no-store"
    end

    def apple
      visit_visitor = resolve
      return gone! unless visit_visitor && WalletPass.apple_configured?

      pass = with_locale(visit_visitor) { WalletPass::Apple.new(visit_visitor) }
      data = with_locale(visit_visitor) { pass.render }
      send_data data, filename: pass.filename, type: "application/vnd.apple.pkpass", disposition: "attachment"
    end

    # Aperçu SIMULÉ du pass (instance de démonstration sans compte Apple ni Google) : son contenu et le même QR d'arrivée,
    # sous la mention « simulation » ; rien n'est ajouté à un portefeuille. 410 neutre ailleurs, comme les autres liens.
    def preview
      visit_visitor = resolve
      return gone! unless visit_visitor && WalletPass.simulated?

      with_locale(visit_visitor) do
        @fields = WalletPass.fields(visit_visitor)
        @qr = QrImage.data_uri(@fields[:token])
        render :preview, layout: "guest"
      end
    end

    def google
      visit_visitor = resolve
      return gone! unless visit_visitor && WalletPass.google_configured?

      redirect_to with_locale(visit_visitor) { WalletPass::Google.new(visit_visitor).save_url }, allow_other_host: true
    end

    private

    def resolve = WalletPass.resolve(params[:token])

    # Lien refusé (pass coupé par l'entité, installation interne, échéance, visite annulée…) : la page « Lien expiré »
    # habituelle des liens visiteur, dans la langue du lien (FR/DE/EN), jamais une page blanche (contrôle au geste, 02/12).
    def gone!
      locale = Tenant::SUPPORTED_LOCALES.include?(params[:locale].to_s) ? params[:locale].to_s : I18n.default_locale
      I18n.with_locale(locale) { render "guest/links/expired", layout: "guest", status: :gone, formats: [ :html ], content_type: "text/html" }
    end

    def with_locale(visit_visitor, &)
      locale = Tenant::SUPPORTED_LOCALES.include?(params[:locale].to_s) ? params[:locale].to_s : visit_visitor.tenant.default_locale
      ActsAsTenant.with_tenant(visit_visitor.tenant) { I18n.with_locale(locale, &) }
    end
  end
end
