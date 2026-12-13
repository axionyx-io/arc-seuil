// Nom lisible d'un groupe de l'annuaire (ordre d'Axionyx du 28/11, lot C) : valeur du PREMIER RDN
// d'un nom distinctif (« cn=Accueil\2C Lausanne,ou=groups,dc=… » → « Accueil, Lausanne »), échappements RFC 4514
// décodés (« \<caractère> », « \<2 chiffres hexadécimaux> » regroupés en octets UTF-8). Affichage seulement : le DN
// enregistré, comparé à la synchronisation et à l'anti-élévation, n'est jamais transformé. Ce qui n'est pas un DN (nom
// de groupe SSO, saisie libre), un nom vide ou une valeur codée en BER (« #04… ») est rendu tel quel.
const HEX = /^[0-9a-f]{2}$/i;

export function groupName(dn: string | null | undefined): string {
  const raw = (dn ?? "").toString();
  const eq = raw.indexOf("=");
  if (eq <= 0) return raw;
  const type = raw.slice(0, eq).trim();
  if (!/^[A-Za-z][A-Za-z0-9-]*$|^\d+(\.\d+)*$/.test(type)) return raw;
  const rest = raw.slice(eq + 1).replace(/^\s+/, "");
  if (rest.startsWith("#")) return raw; // valeur BER : pas de forme lisible

  const bytes: number[] = [];
  let text = "";
  let trailing = ""; // espaces non échappés en fin de valeur : retirés
  const flush = () => {
    if (bytes.length) text += new TextDecoder("utf-8").decode(new Uint8Array(bytes.splice(0)));
  };
  for (let i = 0; i < rest.length; i++) {
    const ch = rest[i];
    if (ch === "\\" && i + 1 < rest.length) {
      const pair = rest.slice(i + 1, i + 3);
      if (HEX.test(pair)) {
        text += trailing;
        trailing = "";
        bytes.push(parseInt(pair, 16));
        i += 2;
        continue;
      }
      flush();
      text += trailing + rest[i + 1];
      trailing = "";
      i += 1;
      continue;
    }
    if (ch === "," || ch === "+" || ch === ";") break; // fin du premier attribut du premier RDN
    flush();
    if (ch === " ") {
      trailing += ch;
      continue;
    }
    text += trailing + ch;
    trailing = "";
  }
  flush();
  if (text.length >= 2 && text.startsWith('"') && text.endsWith('"') && !rest.startsWith('\\"'))
    text = text.slice(1, -1); // forme entre guillemets (RFC 2253)
  return text === "" ? raw : text;
}
