# frozen_string_literal: true

# E-mail à l'hôte à l'arrivée de son visiteur (NOT-01) : nom, entreprise, lieu d'attente, heure et site.
# Contenu minimal (NOT-04) : ni photo, ni coordonnées du visiteur, ni réponses de formulaire, ni règlement.
class HostMailer < ApplicationMailer
  def visitor_arrived
    @check_in = params[:check_in]
    @visitor = @check_in.visitor
    @site = @check_in.site
    @arrived_at = I18n.l(@check_in.arrived_at.in_time_zone(@site.zone), format: :short)
    # ADM-16 : l'entrée où le visiteur attend (citée quand le site en a plusieurs) et son propre lieu d'attente.
    known = @site.known_entrance_key(@check_in.entrance_key) # entrée supprimée : jamais citée sous un autre nom
    @entrance = @site.multiple_entrances? && known ? @site.entrance_name(known) : nil
    @waiting_area = @check_in.waiting_area
    @waiting_area_html = @check_in.waiting_area_email_html # V2 point 15 : mis en forme dans la phrase
    @tenant = @check_in.tenant
    # « Groupe de N personnes » seulement quand UNE personne représente le groupe (borne : responsable et nombre) ; une
    # visite de plusieurs visiteurs nommés dit « Visite de N visiteurs » dans l'avis de chacun (PC3 ; audit neutre du
    # 26/11 : « responsable : la personne ci-dessus » répété pour chaque membre d'un groupe importé).
    named = @check_in.visit.visit_visitors.count
    @group = @check_in.visit.visitor_type.group_visit && named == 1
    @participants = @group ? @check_in.visit.participants_count : named
    values = { "visitor.first_name" => @visitor.first_name, "visitor.name" => @visitor.full_name, "host.name" => @check_in.visit.host_user.name,
               "site.name" => @site.name, "tenant.name" => @tenant.name, "date" => @arrived_at }
    # Sans entreprise : objet sans parenthèses, plus « (—) » (audit neutre du 26/11).
    @company = @check_in.shown_company # déclarée à la borne (point 2 de la fiche V2), sinon celle de la fiche
    default_subject = @company.present? ? t(".subject", visitor: @visitor.full_name, company: @company) : t(".subject_no_company", visitor: @visitor.full_name)
    subject = customize("host_mailer.visitor_arrived", values, default_subject)
    mail(to: @check_in.visit.host_user.email, subject: subject)
  end

  # Visite toujours en cours après l'heure de fin prévue (REC-09) : nom, heure prévue, site. Objet sans nom.
  def visitor_overstay
    @check_in = params[:check_in]
    @visitor = @check_in.visitor
    @site = @check_in.site
    @tenant = @check_in.tenant
    @expected_end = I18n.l(OverstayAlert.expected_end(@check_in).in_time_zone(@site.zone), format: :short) # arrivée tardive comprise
    mail(to: @check_in.visit.host_user.email, subject: t(".subject", site: @site.name))
  end

  # Demande d'approbation d'une visite (VIS-16) à son approbateur : hôte, date, heure, site, nombre de visiteurs, lien
  # vers « Approbations ». Contenu minimal (NOT-04) : ni nom de visiteur, ni motif.
  def approval_requested
    prepare_approval
    @link = "#{root_url.chomp('/')}/app#/approvals"
    mail(subject: t(".subject", host: @visit.host_user.name, date: @when)) # destinataire posé par la remise (Notifier)
  end

  # Visite refusée par l'approbateur (VIS-16), à l'hôte : date, heure, site ; aucune invitation n'est partie.
  # Visite approuvée par un responsable (VIS-16) : le demandeur le sait, les invitations sont parties.
  def visit_approved
    prepare_approval
    mail(subject: t(".subject", date: @when)) # destinataire posé par la remise (Notifier)
  end

  def visit_refused
    prepare_approval
    mail(to: @visit.host_user.email, subject: t(".subject", date: @when))
  end

  # Le visiteur a annulé sa venue par le lien de son invitation (VIS-08 ; audit neutre du 26/11 : la page lui disait
  # « votre hôte en est informé » sans rien envoyer). Nom du visiteur seulement, comme l'avis d'arrivée.
  def visitor_cancelled
    @visit_visitor = params[:visit_visitor]
    @visit = @visit_visitor.visit
    @site = @visit.site
    @tenant = @visit.tenant
    @when = I18n.l(@visit.scheduled_at.in_time_zone(@site.zone), format: :short)
    @name = @visit_visitor.visitor.full_name
    @whole = @visit.status == "cancelled"
    mail(subject: t(".subject", visitor: @name, date: @when)) # destinataire posé par la remise (Notifier)
  end

  private

  def prepare_approval
    @visit = params[:visit]
    @site = @visit.site
    @tenant = @visit.tenant
    @when = I18n.l(@visit.scheduled_at.in_time_zone(@site.zone), format: :short)
    @count = @visit.visit_visitors.count
  end
end
