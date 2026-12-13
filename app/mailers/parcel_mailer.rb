# frozen_string_literal: true

# Avis et relance au destinataire d'un colis reçu à l'accueil (OPT-01) : transporteur, site, lieu d'attente et heure de
# réception. Contenu minimal (NOT-04) : ni référence d'envoi, ni photo de l'étiquette ; l'objet ne nomme personne.
class ParcelMailer < ApplicationMailer
  def parcel_received
    prepare
    mail(subject: t(".subject", site: @site.name))
  end

  def parcel_reminder
    prepare
    mail(subject: t(".subject", site: @site.name))
  end

  private

  def prepare
    @parcel = params[:parcel]
    @site = @parcel.site
    @tenant = @parcel.tenant
    @received_at = I18n.l(@parcel.received_at.in_time_zone(@site.zone), format: :short)
    # Version publiée (part « texts », V2 point 18).
    @waiting_area = (st = @site.site_tenant_for(@tenant)) && TextsPart.site_text(st, :waiting_area)
    # Contenu riche (V2 point 15) : même lieu d'attente mis en forme par le rendu d'e-mail (assaini), dans la phrase.
    @waiting_area_html = st && TextsPart.site_text_email_inline(st, :waiting_area)
    # V2 point 11 : destinataire sans adresse, l'accueil reçoit l'avis à sa place (« À ») ; le texte le dit.
    @host_missing = params[:host_missing] == true
  end
end
