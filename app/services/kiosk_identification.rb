# frozen_string_literal: true

# Identification d'un visiteur au kiosque par son adresse e-mail EXACTE (V2-2, V2-3 ; Axionyx 02/12 : « toute la notion de
# rechercher par nom et prénom doit être remplacée par adresse e-mail ») : jamais une recherche par nom, jamais une
# suggestion ; l'adresse est normalisée (casse, espaces), comparée par son empreinte HMAC (visitors.email_digest), sous la
# portée de l'entité choisie, sur le site de la tablette. Rien n'est écrit ici.
#
# En deux temps (décisions d'Axionyx de 22h00) :
# 1. `arrival`, `departure`, `returning` rendent les CANDIDATS : pour chaque personne, une référence scellée (le jeton
#    QrToken lui-même, origine « email » ou « returning » dans la charge, jamais en clair) et une étiquette « Marie C. »
#    (prénom et initiale du nom), rien d'autre ; une adresse partagée par plusieurs personnes en rend plusieurs ;
# 2. la tablette confirme une référence (IdentificationsController#confirm, via `confirm`) : salutation, hôte, faits.
class KioskIdentification
  Candidate = Data.define(:kind, :token, :visitor, :visit_visitor, :check_in) do
    def label = KioskIdentification.label(visitor)
    def as_json(*) = { ref: token, label: label }
  end

  def initialize(site:, tenant:)
    @site = site
    @tenant = tenant
  end

  # « Marie C. » : prénom et initiale du nom ; sans prénom, l'initiale seule (« C. »).
  def self.label(visitor)
    [ visitor.first_name.to_s.strip.presence, visitor.last_name.to_s.strip.first.presence&.then { |i| "#{i}." } ].compact.join(" ")
  end

  # Participations ATTENDUES aujourd'hui sur ce site (jour du site), une par personne : la plus proche de l'heure.
  def arrival(email)
    digest = Visitor.email_digest_for(email)
    return [] if digest.nil?

    zone = @site.zone
    now = Time.current
    visits = Visit.expected.where(site_id: @site.id).on_day(now.in_time_zone(zone).to_date, zone)
    VisitVisitor.where(visit: visits, status: "expected").joins(:visitor).where(visitors: { email_digest: digest })
                .includes(:visitor, visit: %i[host_user visitor_type]).to_a
                .group_by(&:visitor_id).values
                .map { |list| list.min_by { |vv| [ (vv.visit.scheduled_at - now).abs, vv.id ] } }
                .sort_by { |vv| [ self.class.label(vv.visitor), vv.id ] }
                .map do |vv|
      Candidate.new(kind: "appointment", token: QrToken.arrival(vv, expires_at: QrToken::SEARCH_TTL.from_now, origin: "email"),
                    visitor: vv.visitor, visit_visitor: vv, check_in: nil)
    end
  end

  # Passages OUVERTS du jour sur ce site, un par personne : jeton de sortie de 15 minutes.
  def departure(email)
    digest = Visitor.email_digest_for(email)
    return [] if digest.nil?

    today = Time.current.in_time_zone(@site.zone).all_day
    CheckIn.present.where(site_id: @site.id, arrived_at: today).joins(:visitor).where(visitors: { email_digest: digest })
           .includes(:visitor).order(arrived_at: :desc).to_a.uniq(&:visitor_id)
           .sort_by { |check_in| [ self.class.label(check_in.visitor), check_in.id ] }
           .map do |check_in|
      Candidate.new(kind: "departure", token: QrToken.departure(check_in, expires_at: QrToken::SEARCH_TTL.from_now),
                    visitor: check_in.visitor, visit_visitor: nil, check_in: check_in)
    end
  end

  # « Je suis déjà venu·e » : rendez-vous du jour d'abord (même suite que le QR) ; puis chaque personne déjà venue (au
  # moins un passage) sans rendez-vous aujourd'hui, jamais une fiche anonymisée.
  def returning(email)
    appointments = arrival(email)
    digest = Visitor.email_digest_for(email)
    return appointments if digest.nil?

    known = appointments.map { |candidate| candidate.visitor.id }
    came = Visitor.listed.where(email_digest: digest).where.not(id: known).joins(:check_ins).distinct.to_a
                  .sort_by { |visitor| [ self.class.label(visitor), visitor.id ] }
    appointments + came.map do |visitor|
      Candidate.new(kind: "returning", token: QrToken.returning(visitor, origin: "returning"), visitor: visitor, visit_visitor: nil, check_in: nil)
    end
  end
end
