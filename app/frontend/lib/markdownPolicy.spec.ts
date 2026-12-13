import { describe, expect, it } from "vitest";
import { BODY_MAX, FILE_MAX_BYTES, parseMarkdownPolicy } from "./markdownPolicy";

// Guide de migration SaaS (CDC §11.1, Q-L3-17) : import des règlements en Markdown.
const bytes = (text: string) => new TextEncoder().encode(text).buffer as ArrayBuffer;

describe("parseMarkdownPolicy (migration SaaS, Q-L3-17)", () => {
  it("prend le titre de la première ligne « # … » et garde le reste comme texte", () => {
    const result = parseMarkdownPolicy(
      bytes(
        String.fromCharCode(0xfeff) +
          "# Consignes de sécurité\r\n\r\n## En cas d'alarme\r\n\r\n- Restez avec votre hôte.\r\n",
      ),
    );
    expect(result).toEqual({
      ok: true,
      title: "Consignes de sécurité",
      body: "## En cas d'alarme\n\n- Restez avec votre hôte.",
    });
  });

  it("sans titre de premier niveau, garde tout le texte et ne propose pas de titre", () => {
    expect(parseMarkdownPolicy(bytes("## Accès\n\nBadge visible."))).toEqual({
      ok: true,
      title: null,
      body: "## Accès\n\nBadge visible.",
    });
  });

  it("refuse un fichier vide, un titre seul, un encodage autre qu'UTF-8 et un texte trop long", () => {
    expect(parseMarkdownPolicy(bytes("  \n"))).toEqual({ ok: false, error: "empty" });
    expect(parseMarkdownPolicy(bytes("# Titre seul\n"))).toEqual({ ok: false, error: "empty" });
    const latin1 = new Uint8Array([0x52, 0xe8, 0x67, 0x6c, 0x65]).buffer; // « Règle » en ISO-8859-1
    expect(parseMarkdownPolicy(latin1)).toEqual({ ok: false, error: "encoding" });
    expect(parseMarkdownPolicy(bytes("a".repeat(BODY_MAX + 1)))).toEqual({ ok: false, error: "too_long" });
    expect(parseMarkdownPolicy(new ArrayBuffer(FILE_MAX_BYTES + 1))).toEqual({
      ok: false,
      error: "too_long",
    });
  });
});
