# Annuaire OpenLDAP de développement et de CI (profil `ldap`) : image construite depuis le paquet
# Debian, sans dépendance à une image tierce. Overlay memberOf, TLS auto-signé (LDAPS sur 636).
FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && apt-get install -y --no-install-recommends slapd ldap-utils openssl ca-certificates procps && \
    rm -rf /var/lib/apt/lists/*

COPY bootstrap.ldif /bootstrap/bootstrap.ldif
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 389 636
ENTRYPOINT ["/entrypoint.sh"]
