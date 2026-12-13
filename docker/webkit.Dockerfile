# Image de la passe Safari (bin/webkit-pass --build) : l'image de test (étape `test` du Dockerfile, Chromium seul) plus les
# moteurs WebKit et Firefox de Playwright, de la MÊME version (playwright déjà installé globalement dans l'étape
# `browser`). Firefox : regeste clavier G du 07/12 (M2, focus du jumeau de tablette propre à Firefox), exemples `:firefox`.
# Jamais utilisée par bin/ci ni en production ; quelques centaines de Mo de plus que l'image de base.
ARG BASE=seuil-test:local
FROM ${BASE}
USER root
RUN PLAYWRIGHT_BROWSERS_PATH=/ms-playwright playwright install --with-deps webkit firefox && \
    chmod -R a+rX /ms-playwright && \
    rm -rf /var/lib/apt/lists/* /root/.npm
USER app
