# frozen_string_literal: true

# Agrégat quotidien des heures des intervenants (STA-05) : par jour (fuseau du site), site, type « intervenant » et
# entreprise. Aucun nom de personne : des comptes et des minutes ; l'entreprise reste chiffrée. Conservé après la purge
# des visites (RGPD-02), comme DailyStat.
class ContractorStat < ApplicationRecord
  include TenantScoped

  belongs_to :site
  belongs_to :visitor_type

  encrypts :company
end
