// Exigences couvertes : §7.5-a, §7.5-f (refonte visuelle du 27/11) : au téléphone, chaque valeur d'un tableau dit sa colonne.
import { describe, expect, it } from "vitest";
import { labelCells, markShortCells } from "@/lib/table_labels";

describe("labelCells", () => {
  it("donne à chaque cellule le titre de sa colonne, colonnes fusionnées comprises", () => {
    document.body.innerHTML = `<table class="table"><thead><tr><th>Rôle</th><th>Permissions</th><th>Membres</th></tr></thead>
      <tbody><tr><td>Administrateur</td><td>…</td><td>1</td></tr><tr><td colspan="2">Accueil</td><td>3</td></tr></tbody></table>`;
    labelCells(document.body);
    const rows = Array.from(document.querySelectorAll("tbody tr")).map((tr) =>
      Array.from((tr as HTMLTableRowElement).cells).map((c) => c.dataset.label),
    );
    expect(rows).toEqual([
      ["Rôle", "Permissions", "Membres"],
      ["Rôle", "Membres"],
    ]);
  });

  it("ne touche pas un tableau sans en-tête", () => {
    document.body.innerHTML = `<table class="table"><tbody><tr><td>x</td></tr></tbody></table>`;
    expect(labelCells(document.body)).toBe(0);
    expect((document.querySelector("td") as HTMLElement).dataset.label).toBeUndefined();
  });

  it("garde d'un bloc les cellules courtes et les parties courtes d'une cellule longue", () => {
    document.body.innerHTML = `<table class="table"><tbody><tr>
      <td>28 nov. 2026, 10:00</td>
      <td>Ada Lovelace<span> (Analytical Engines Ltd)</span> et une longue note qui peut se couper</td>
      <td><button>Générer un code</button></td></tr></tbody></table>`;
    markShortCells(document.body);
    const cells = document.querySelectorAll("td");
    expect(cells[0]!.classList.contains("cell-short")).toBe(true);
    expect(cells[1]!.classList.contains("cell-short")).toBe(false);
    expect(cells[1]!.querySelector("span")!.classList.contains("cell-part")).toBe(true);
    expect(cells[2]!.classList.contains("cell-short")).toBe(false);
    expect(markShortCells(document.body)).toBe(0);
  });
});
