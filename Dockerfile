# syntax=docker/dockerfile:1.7
# Arc Seuil — image de développement, de test et de CI.
# Toute la chaîne (Ruby, Node, MySQL client, Chromium pour les tests système)
# vit dans l'image : aucun outil n'est requis sur la machine hôte hormis Docker.

# Versions EXACTES (rejeu sur installation neuve du 23/10 : l'étiquette flottante ruby:3.4 est passée à 3.4.12 alors
# que .ruby-version fixait 3.4.11, et bundle refusait de démarrer). Changer de version = changer aussi .ruby-version.
# 3.4.11 → 3.4.13 le 27/11/2026 : CVE-2026-132825 (exécution de code à distance, signalée par Brakeman 8.1.1).
ARG RUBY_IMAGE=ruby:3.4.13-slim-bookworm
ARG NODE_IMAGE=node:22.23.4-bookworm-slim
# Client MySQL ORACLE (essai d'installation en conteneurs du 10/12, Axionyx 13h07-13h12, ADR-0002 et ADR-0018) : le client MariaDB de Debian
# (default-mysql-client) ignore --ssl-mode, que Rails lui passe pour charger db/structure.sql. Avec lui, « Exiger » ou
# « Vérifier » vers une base externe échouait. Et --ssl seul retombe EN CLAIR face à un serveur sans TLS (mesuré). On
# copie donc mysql, mysqldump et mysqladmin de l'image officielle, figée par l'empreinte de son INDEX multi-arch
# (amd64 et arm64) : même version que le serveur fourni (compose*.yaml), sans dépôt ni clé tiers. Aucune bibliothèque
# n'est copiée : seule libncurses.so.6 manquait, fournie par libncurses6 de Debian. Mise à jour de l'empreinte :
# docs/developpement.md.
ARG MYSQL_CLIENT_IMAGE=mysql:8.4.11@sha256:0f51e63e537a1f176423fa03ef559aabe6fa4372a53160a44bc7e75da7d15364

FROM ${MYSQL_CLIENT_IMAGE} AS mysql-client

FROM ${NODE_IMAGE} AS node

# ---------------------------------------------------------------------------
# base : Ruby + Node + bibliothèques natives (mysql2, vips, yaml, graphviz) ; age et ssh-keygen chiffrent et signent les sauvegardes (DISP-05)
# ---------------------------------------------------------------------------
FROM ${RUBY_IMAGE} AS base

ENV LANG=C.UTF-8 \
    BUNDLE_PATH=/bundle \
    BUNDLE_APP_CONFIG=/bundle/config \
    BUNDLE_JOBS=4 \
    GEM_HOME=/bundle \
    PATH=/bundle/bin:/app/bin:/app/node_modules/.bin:$PATH \
    RUBY_YJIT_ENABLE=1

RUN apt-get update -qq && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential pkg-config git curl ca-certificates \
      default-libmysqlclient-dev libncurses6 \
      libyaml-dev libvips graphviz tzdata \
      libffi-dev libssl-dev age openssh-client \
      fonts-wqy-microhei libicu72 && \
    rm -rf /var/lib/apt/lists/*

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s /usr/local/lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && \
    ln -s /usr/local/lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx && \
    ln -s /usr/local/lib/node_modules/corepack/dist/corepack.js /usr/local/bin/corepack
# Contrôle au build : aucune bibliothèque manquante, version = celle du tag figé, plus aucun client MariaDB ; mysql2
# (lié à libmariadb3, MariaDB Connector/C) reste chargeable. /etc/mysql reste (mariadb-common, dépendance de libmariadb3)
# et le client Oracle le lit : aucune option TLS n'y doit être héritée (--print-defaults, revue de code 13h47 : sinon échec).
# Licence (GPLv2 avec exception FOSS d'Oracle) et README du paquet serveur de l'image source, copiés avec le client ;
# le build échoue s'ils manquent ou ne sont pas ceux de la version figée.
ARG MYSQL_CLIENT_IMAGE
COPY --from=mysql-client /usr/bin/mysql /usr/bin/mysqldump /usr/bin/mysqladmin /opt/mysql-client/bin/
COPY --from=mysql-client /usr/share/doc/mysql-community-server-minimal/LICENSE /usr/share/doc/mysql-community-server-minimal/README /opt/mysql-client/
RUN ln -s /opt/mysql-client/bin/mysql /opt/mysql-client/bin/mysqldump /opt/mysql-client/bin/mysqladmin /usr/local/bin/ && \
    version="${MYSQL_CLIENT_IMAGE#mysql:}" && version="${version%%@*}" && \
    if ldd /opt/mysql-client/bin/* | grep "not found"; then echo "client MySQL : bibliothèque manquante" >&2; exit 1; fi && \
    for b in mysql mysqldump mysqladmin; do "$b" --version | grep -q "Ver ${version} for Linux .*(MySQL Community Server - GPL)" || \
      { echo "client MySQL : $b n'est pas Oracle ${version} : $($b --version)" >&2; exit 1; }; done && \
    for b in mariadb mariadb-dump mariadb-admin; do if command -v "$b" >/dev/null 2>&1; then echo "client MariaDB encore présent : $b" >&2; exit 1; fi; done && \
    for b in mysql mysqldump; do defaults=$("$b" --print-defaults) || { echo "client MySQL : $b --print-defaults en échec" >&2; exit 1; }; \
      case "$defaults" in *[Ss][Ss][Ll]*) echo "client MySQL : option TLS héritée d'un fichier d'options (/etc/mysql) : ${defaults}" >&2; exit 1 ;; esac; done && \
    grep -q "^MySQL ${version} Community\$" /opt/mysql-client/LICENSE || { echo "client MySQL : licence d'Oracle absente ou d'une autre version" >&2; exit 1; } && \
    mysql --version

# Utilisateur non root dont l'uid/gid reprennent ceux de la personne qui développe,
# pour que les fichiers écrits dans le dépôt monté lui appartiennent.
ARG UID=1001
ARG GID=1001
RUN groupadd -g ${GID} app 2>/dev/null || true && \
    useradd -m -u ${UID} -g ${GID} -s /bin/bash app && \
    mkdir -p /app /app/node_modules /app/tmp /app/log /app/storage /bundle && \
    chown -R ${UID}:${GID} /app /bundle

WORKDIR /app

# ---------------------------------------------------------------------------
# browser : Chromium et ses dépendances pour Capybara + Playwright (tests système).
# Présent dans dev ET test : « docker compose run --rm -e RAILS_ENV=test web bin/rspec spec/system »
# exécute réellement les parcours (recette du lot 0 : specs système jamais « pending »).
# ---------------------------------------------------------------------------
FROM base AS browser
ARG PLAYWRIGHT_VERSION=1.64.1
RUN npm install -g playwright@${PLAYWRIGHT_VERSION} && \
    PLAYWRIGHT_BROWSERS_PATH=/ms-playwright playwright install --with-deps chromium && \
    chmod -R a+rX /ms-playwright && \
    rm -rf /var/lib/apt/lists/* /root/.npm
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright \
    PLAYWRIGHT_CLI=/usr/local/bin/playwright

# ---------------------------------------------------------------------------
# dev : image de travail (bundle et node_modules vivent dans des volumes nommés)
# ---------------------------------------------------------------------------
FROM browser AS dev
USER app
EXPOSE 3400 3401
CMD ["bin/dev"]

# ---------------------------------------------------------------------------
# test : même base, commande bin/ci (service `ci` du compose)
# ---------------------------------------------------------------------------
FROM browser AS test
USER app
CMD ["bin/ci"]

# ---------------------------------------------------------------------------
# production : image autonome pour un déploiement Kamal 2 (CDC §3.2 l. 127, §8.1 l. 870 ; config/deploy.yml) ou un
# hébergement propre. Code, gems et assets construits DANS l'image (aucun montage du dépôt) ; ni Chromium ni outils de
# test ; utilisateur non root ; Thruster devant Puma sur le port 8080 (sans privilège). Aucun secret n'entre dans
# l'image : les assets se construisent avec une clé factice (SECRET_KEY_BASE_DUMMY), tout le reste vient de
# l'environnement au démarrage (.kamal/secrets, .env).
#   docker build --target production -t seuil:production .
# ---------------------------------------------------------------------------
FROM base AS production-build
ENV RAILS_ENV=production \
    BUNDLE_WITHOUT=development:test \
    BUNDLE_DEPLOYMENT=1
USER app
COPY --chown=app:app Gemfile Gemfile.lock .ruby-version ./
RUN bundle install && rm -rf /bundle/cache
COPY --chown=app:app package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY --chown=app:app . .
RUN SECRET_KEY_BASE_DUMMY=1 bin/rails assets:precompile && \
    bundle exec bootsnap precompile app/ lib/ && \
    rm -rf node_modules tmp/cache

# Image finale (revue Axionyx de 11953d9, LOW) : Ruby seul et les bibliothèques d'exécution (MySQL, libvips,
# fuseaux horaires, age et ssh-keygen des sauvegardes, police des idéogrammes de la liste d'urgence : PdfFonts, ICU de
# l'arabe et de l'hébreu : BidiText) ;
# ni compilateur, ni git, ni Node, ni Chromium.
FROM ${RUBY_IMAGE} AS production
ENV LANG=C.UTF-8 \
    RAILS_ENV=production \
    BUNDLE_PATH=/bundle \
    BUNDLE_APP_CONFIG=/bundle/config \
    BUNDLE_WITHOUT=development:test \
    BUNDLE_DEPLOYMENT=1 \
    GEM_HOME=/bundle \
    PATH=/bundle/bin:/app/bin:$PATH \
    RUBY_YJIT_ENABLE=1 \
    HTTP_PORT=8080 \
    TARGET_PORT=3000
RUN apt-get update -qq && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl libmariadb3 libncurses6 libvips42 libyaml-0-2 tzdata age openssh-client \
      fonts-wqy-microhei libicu72 && \
    rm -rf /var/lib/apt/lists/*
# Contrôle au build : aucune bibliothèque manquante, version = celle du tag figé, plus aucun client MariaDB ; mysql2
# (lié à libmariadb3, MariaDB Connector/C) reste chargeable. /etc/mysql reste (mariadb-common, dépendance de libmariadb3)
# et le client Oracle le lit : aucune option TLS n'y doit être héritée (--print-defaults, revue de code 13h47 : sinon échec).
# Licence (GPLv2 avec exception FOSS d'Oracle) et README du paquet serveur de l'image source, copiés avec le client ;
# le build échoue s'ils manquent ou ne sont pas ceux de la version figée.
ARG MYSQL_CLIENT_IMAGE
COPY --from=mysql-client /usr/bin/mysql /usr/bin/mysqldump /usr/bin/mysqladmin /opt/mysql-client/bin/
COPY --from=mysql-client /usr/share/doc/mysql-community-server-minimal/LICENSE /usr/share/doc/mysql-community-server-minimal/README /opt/mysql-client/
RUN ln -s /opt/mysql-client/bin/mysql /opt/mysql-client/bin/mysqldump /opt/mysql-client/bin/mysqladmin /usr/local/bin/ && \
    version="${MYSQL_CLIENT_IMAGE#mysql:}" && version="${version%%@*}" && \
    if ldd /opt/mysql-client/bin/* | grep "not found"; then echo "client MySQL : bibliothèque manquante" >&2; exit 1; fi && \
    for b in mysql mysqldump mysqladmin; do "$b" --version | grep -q "Ver ${version} for Linux .*(MySQL Community Server - GPL)" || \
      { echo "client MySQL : $b n'est pas Oracle ${version} : $($b --version)" >&2; exit 1; }; done && \
    for b in mariadb mariadb-dump mariadb-admin; do if command -v "$b" >/dev/null 2>&1; then echo "client MariaDB encore présent : $b" >&2; exit 1; fi; done && \
    for b in mysql mysqldump; do defaults=$("$b" --print-defaults) || { echo "client MySQL : $b --print-defaults en échec" >&2; exit 1; }; \
      case "$defaults" in *[Ss][Ss][Ll]*) echo "client MySQL : option TLS héritée d'un fichier d'options (/etc/mysql) : ${defaults}" >&2; exit 1 ;; esac; done && \
    grep -q "^MySQL ${version} Community\$" /opt/mysql-client/LICENSE || { echo "client MySQL : licence d'Oracle absente ou d'une autre version" >&2; exit 1; } && \
    mysql --version
ARG UID=1001
ARG GID=1001
RUN groupadd -g ${GID} app 2>/dev/null || true && useradd -m -u ${UID} -g ${GID} -s /bin/bash app
WORKDIR /app
COPY --from=production-build --chown=app:app /bundle /bundle
COPY --from=production-build --chown=app:app /app /app
# mysql2 chargeable dans l'image finale (libmariadb3 gardée après le retrait du client MariaDB).
RUN bundle exec ruby -e 'require "mysql2"; puts "mysql2 #{Mysql2::VERSION}, client #{Mysql2::Client.info[:version]}"'
# /config et /migration : volumes seuil_config et seuil_migration de l'installation par l'assistant
# (compose.community.yaml, docs/installation-assistant.md) ; créés ici au nom de app pour qu'un volume nommé neuf en
# hérite (0700). storage, tmp et log : écrits par l'application.
RUN mkdir -p /config /migration /app/storage /app/tmp /app/log && \
    chown app:app /config /migration /app/storage /app/tmp /app/log && chmod 0700 /config /migration
USER app
EXPOSE 8080
CMD ["bin/thrust", "bin/rails", "server"]
