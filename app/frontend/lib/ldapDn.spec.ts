// Exigences couvertes : ADM-09, INT-01 (ordre d'Axionyx du 28/11, lot C) : un groupe de l'annuaire
// s'affichait en nom distinctif brut (« cn=…,ou=…,dc=… ») ; il se lit maintenant par son nom (valeur du premier RDN),
// échappements LDAP décodés (RFC 4514 : « \, », « \2C », octets UTF-8 « \C3\A9 »), le DN complet restant accessible.
import { describe, expect, it } from "vitest";
import { groupName } from "./ldapDn";

describe("groupName (nom lisible d'un groupe de l'annuaire)", () => {
  it("lit la valeur du premier RDN, quel que soit son type", () => {
    expect(groupName("cn=Seuil-Admins,ou=groups,dc=acme,dc=example")).toBe("Seuil-Admins");
    expect(groupName("CN=Accueil Lausanne,OU=Groupes,DC=acme,DC=example")).toBe("Accueil Lausanne");
    expect(groupName("ou=Sécurité,dc=acme,dc=example")).toBe("Sécurité");
    expect(groupName("  cn = Portiers ,ou=groups,dc=acme,dc=example")).toBe("Portiers");
  });

  it("décode les échappements d'un caractère spécial (« \\, », « \\+ », « \\\\ », « \\\" », « \\# » en tête)", () => {
    expect(groupName("cn=Accueil\\, Lausanne,ou=groups,dc=acme,dc=example")).toBe("Accueil, Lausanne");
    expect(groupName("cn=R\\+D,ou=groups,dc=acme,dc=example")).toBe("R+D");
    expect(groupName("cn=A\\\\B,dc=acme")).toBe("A\\B");
    expect(groupName('cn=\\"Cadres\\",dc=acme')).toBe('"Cadres"');
    expect(groupName("cn=\\#1 Équipe,dc=acme")).toBe("#1 Équipe");
    expect(groupName("cn=\\ Espace\\ ,dc=acme")).toBe(" Espace ");
  });

  it("décode les échappements hexadécimaux, octets UTF-8 compris, en majuscules ou minuscules", () => {
    expect(groupName("cn=Accueil\\2C Lausanne,dc=acme")).toBe("Accueil, Lausanne");
    expect(groupName("cn=S\\C3\\A9curit\\C3\\A9,ou=groups,dc=acme")).toBe("Sécurité");
    expect(groupName("cn=s\\c3\\a9curit\\c3\\a9,ou=groups,dc=acme")).toBe("sécurité"); // DN normalisé en minuscules
    expect(groupName("cn=Z\\C3\\BCrich \\E2\\82\\AC,dc=acme")).toBe("Zürich €");
  });

  it("garde le premier attribut d'un RDN à plusieurs valeurs, et une virgule échappée n'ouvre pas de RDN", () => {
    expect(groupName("cn=Accueil+ou=Lausanne,dc=acme")).toBe("Accueil");
    expect(groupName("cn=a\\,b\\,c,ou=x,dc=acme")).toBe("a,b,c");
  });

  it("rend la saisie telle quelle si ce n'est pas un DN, ou si le nom est vide ou un codage BER (« #04… »)", () => {
    expect(groupName("Seuil-Admins")).toBe("Seuil-Admins");
    expect(groupName("cn=,dc=acme")).toBe("cn=,dc=acme");
    expect(groupName("cn=#04024869,dc=acme")).toBe("cn=#04024869,dc=acme");
    expect(groupName("")).toBe("");
    expect(groupName(null)).toBe("");
  });

  it("une séquence d'octets invalide ne casse rien (caractère de remplacement, jamais d'exception)", () => {
    expect(() => groupName("cn=\\FF\\FE,dc=acme")).not.toThrow();
    expect(groupName("cn=Fin\\,dc=acme")).toBe("Fin,dc=acme");
  });
});
