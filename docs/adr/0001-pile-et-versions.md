# ADR-0001 — Pile et versions épinglées

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §8.1, §7.6

## Contexte
Le CDC impose Ruby 3.4+, Rails 8.x « dernière version stable », MySQL 8.4 LTS, Vue 3 + TypeScript via vite_rails,
Solid Queue/Cache/Cable, Pundit, acts_as_tenant, net-ldap. Les versions doivent être reproductibles d'une machine
à l'autre et suivies dans le temps.

## Décision
- Ruby **3.4.11** (image `ruby:3.4-slim-bookworm`, `.ruby-version`). Ruby 4.0 existe mais la ligne 3.4 reste
  maintenue et correspond au CDC ; passage à 4.x = nouvelle ADR.
- Rails **8.1.4** (dernière stable au 21/10/2026 ; 8.2 non publié en stable). Contrainte `~> 8.1` dans le Gemfile,
  version exacte dans `Gemfile.lock`.
- MySQL **8.4 LTS** (image `mysql:8.4`, 8.4.11 mesuré), adaptateur `mysql2` (trilogy possible plus tard : même SQL).
- Node 22 LTS, Vite 8, Vue 3.5, Pinia 3, Vue Router 4, vue-i18n 11, vite_rails 3.11.
- Gems structurantes : acts_as_tenant 2.2, pundit 2.5, net-ldap 0.21, rotp 6, bcrypt, prawn, rqrcode, icalendar,
  rack-attack, rswag, rails-i18n ; ruby-saml 1.18.1 (licence MIT, SAML d'INT-09, lot 4 ; tire nokogiri et rexml déjà
  présents ; 1.18.x corrige CVE-2025-25291 et CVE-2025-25292, bundler-audit propre au 14/11/2026).
- Mises à jour : Dependabot hebdomadaire groupé ; toute montée de version majeure passe par `bin/ci` vert et une
  note de changelog.

## Conséquences
Installation identique partout (Docker) ; les versions se lisent dans `Gemfile.lock`, `package-lock.json`,
`Dockerfile`. Le client MySQL de l'image est celui de Debian (MariaDB) : le dump SQL est nettoyé
(`lib/tasks/seuil.rake`) pour rester stable.

## Alternatives écartées
PostgreSQL (hors CDC) ; Ruby 4.0 (non requis, moins éprouvé avec les gems choisies) ; Redis (inutile, cf. ADR-0012).
