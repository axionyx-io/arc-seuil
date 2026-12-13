#!/bin/bash
# Annuaire OpenLDAP de développement et de CI : suffixe dc=acme,dc=example, compte de service, overlay memberOf,
# LDAPS auto-signé, comptes de démonstration (bootstrap.ldif).
#
# Seules les DONNÉES sont dans le volume (/var/lib/ldap). La configuration (cn=config dans /etc/ldap/slapd.d) n'est pas
# un volume : elle est RÉGÉNÉRÉE à chaque démarrage depuis les variables. Avant (13/11), elle n'était écrite qu'au
# premier démarrage (marqueur dans le volume) : un conteneur recréé sur un volume déjà rempli repartait avec la
# configuration Debian par défaut de l'image (autre suffixe, sans certificat) → « ldap_bind: Invalid credentials » et
# sonde malsaine. Les mots de passe du compte de service et des comptes de démonstration sont aussi réalignés sur les
# variables à chaque démarrage : un .env régénéré ne laisse plus un annuaire aux anciens secrets.
set -euo pipefail
: "${LDAP_ADMIN_PASSWORD:=admin-dev-only}"
: "${LDAP_BIND_PASSWORD:=service-dev-only}"
: "${LDAP_USER_PASSWORD:=acme-demo-password}"

DATA=/var/lib/ldap
TLS="$DATA/.seuil-tls" # certificat gardé avec les données : stable d'une recréation à l'autre
SUFFIX="dc=acme,dc=example"
ADMIN_DN="cn=admin,$SUFFIX"

# Données d'une initialisation interrompue (marqueur absent) : on repart de zéro, comme avant.
if [ ! -f "$DATA/.seuil-initialized" ]; then
  rm -rf "${DATA:?}"/* "${DATA:?}"/.seuil-tls
fi
mkdir -p /etc/ldap/slapd.d "$DATA" "$TLS"

if [ ! -s "$TLS/cert.pem" ] || [ ! -s "$TLS/key.pem" ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=openldap" \
    -addext "subjectAltName=DNS:openldap,DNS:localhost" \
    -keyout "$TLS/key.pem" -out "$TLS/cert.pem" >/dev/null 2>&1
fi

ADMIN_HASH=$(slappasswd -s "$LDAP_ADMIN_PASSWORD")
cat > /tmp/config.ldif <<CONF
dn: cn=config
objectClass: olcGlobal
cn: config
olcTLSCertificateFile: $TLS/cert.pem
olcTLSCertificateKeyFile: $TLS/key.pem
olcTLSProtocolMin: 3.3

dn: cn=schema,cn=config
objectClass: olcSchemaConfig
cn: schema

include: file:///etc/ldap/schema/core.ldif
include: file:///etc/ldap/schema/cosine.ldif
include: file:///etc/ldap/schema/inetorgperson.ldif
include: file:///etc/ldap/schema/nis.ldif

dn: cn=module{0},cn=config
objectClass: olcModuleList
cn: module{0}
olcModulePath: /usr/lib/ldap
olcModuleLoad: back_mdb.la
olcModuleLoad: memberof.la
olcModuleLoad: refint.la

dn: olcDatabase={-1}frontend,cn=config
objectClass: olcDatabaseConfig
objectClass: olcFrontendConfig
olcDatabase: {-1}frontend

dn: olcDatabase={0}config,cn=config
objectClass: olcDatabaseConfig
olcDatabase: {0}config
olcRootDN: cn=admin,cn=config
olcRootPW: ${ADMIN_HASH}

dn: olcDatabase={1}mdb,cn=config
objectClass: olcDatabaseConfig
objectClass: olcMdbConfig
olcDatabase: {1}mdb
olcDbDirectory: $DATA
olcSuffix: $SUFFIX
olcRootDN: $ADMIN_DN
olcRootPW: ${ADMIN_HASH}
olcDbIndex: objectClass eq
olcDbIndex: uid eq
olcDbIndex: cn,mail eq,sub
olcDbIndex: entryUUID eq
olcDbIndex: memberOf eq
olcAccess: to attrs=userPassword by self write by anonymous auth by dn.exact="cn=seuil,ou=services,$SUFFIX" read by * none
olcAccess: to * by self read by dn.exact="cn=seuil,ou=services,$SUFFIX" read by users read by * none

dn: olcOverlay=memberof,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcMemberOf
olcOverlay: memberof
olcMemberOfRefInt: TRUE
olcMemberOfGroupOC: groupOfNames
olcMemberOfMemberAD: member
olcMemberOfMemberOfAD: memberOf

dn: olcOverlay=refint,olcDatabase={1}mdb,cn=config
objectClass: olcOverlayConfig
objectClass: olcRefintConfig
olcOverlay: refint
olcRefintAttribute: member
CONF
rm -rf /etc/ldap/slapd.d/*
slapadd -n 0 -F /etc/ldap/slapd.d -l /tmp/config.ldif >/dev/null
rm -f /tmp/config.ldif
chown -R openldap:openldap /etc/ldap/slapd.d "$DATA"
chmod 600 "$TLS/key.pem"

# slapd provisoire sur le seul socket local (ldapi), le temps d'écrire les comptes : invisible de la sonde et des
# clients, qui ne voient l'annuaire qu'une fois prêt (sinon la sonde le croit sain puis il redémarre sous elle).
LOCAL="ldapi://%2Frun%2Fslapd%2Fseuil-init.sock"
mkdir -p /run/slapd && chown openldap:openldap /run/slapd
/usr/sbin/slapd -h "$LOCAL" -u openldap -g openldap -F /etc/ldap/slapd.d
ready=0
for _ in $(seq 1 30); do
  if ldapwhoami -x -H "$LOCAL" -D "$ADMIN_DN" -w "$LDAP_ADMIN_PASSWORD" >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
[ "$ready" = 1 ] || { echo "openldap : slapd provisoire injoignable" >&2; exit 1; }

SERVICE_HASH=$(slappasswd -s "$LDAP_BIND_PASSWORD")
USER_HASH=$(slappasswd -s "$LDAP_USER_PASSWORD")
if [ ! -f "$DATA/.seuil-initialized" ]; then
  # Premier démarrage : entrées ajoutées par ldapadd (et non slapadd) pour que l'overlay memberOf les traite.
  sed -e "s|__SERVICE_PASSWORD__|$SERVICE_HASH|" -e "s|__USER_PASSWORD__|$USER_HASH|" /bootstrap/bootstrap.ldif > /tmp/bootstrap.ldif
  ldapadd -x -H "$LOCAL" -D "$ADMIN_DN" -w "$LDAP_ADMIN_PASSWORD" -f /tmp/bootstrap.ldif >/dev/null
  rm -f /tmp/bootstrap.ldif
  touch "$DATA/.seuil-initialized"
else
  # Volume déjà rempli : mots de passe réalignés sur les variables (comptes porteurs d'un mot de passe dans bootstrap.ldif).
  awk -v s="$SERVICE_HASH" -v u="$USER_HASH" '
    /^dn: / { dn = $0 }
    /^userPassword: __SERVICE_PASSWORD__$/ { print dn; print "changetype: modify"; print "replace: userPassword"; print "userPassword: " s; print "" }
    /^userPassword: __USER_PASSWORD__$/ { print dn; print "changetype: modify"; print "replace: userPassword"; print "userPassword: " u; print "" }
  ' /bootstrap/bootstrap.ldif > /tmp/passwords.ldif
  # -c : une entrée retirée volontairement par un test ne bloque pas le démarrage.
  ldapmodify -c -x -H "$LOCAL" -D "$ADMIN_DN" -w "$LDAP_ADMIN_PASSWORD" -f /tmp/passwords.ldif >/dev/null || true
  rm -f /tmp/passwords.ldif
fi
kill "$(cat /run/slapd/slapd.pid 2>/dev/null || pgrep -x slapd)"
for _ in $(seq 1 20); do pgrep -x slapd >/dev/null || break; sleep 0.5; done

exec /usr/sbin/slapd -h "ldap:/// ldaps:///" -u openldap -g openldap -F /etc/ldap/slapd.d -d 0
