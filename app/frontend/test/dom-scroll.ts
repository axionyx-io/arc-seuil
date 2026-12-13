// Garde de toute la suite Vitest (CI publique export 8 du 12/12, rouge) : jsdom n'a pas les méthodes de défilement des
// éléments (scrollIntoView, scrollBy, scrollTo), et celles de window n'y sont que des bouchons « not implemented ».
// Un appel depuis un nextTick (JourneysTab.vue, ajout au clavier) levait alors un TypeError hors de l'exemple :
// 12 « Unhandled Rejection », exemples verts mais Vitest en échec (rc=1). Tous les navigateurs visés ont ces méthodes ;
// le code de l'application ne les garde donc pas, la suite les fournit comme des appels sans effet (jsdom n'a pas de
// mise en page : il n'y a rien à faire défiler). Une spec qui veut vérifier l'appel l'espionne (vi.spyOn).
// Branchée par vitest.config.ts (setupFiles). Témoin : dom-scroll.spec.ts.
// Les specs en environnement node (// @vitest-environment node : pdf_import) n'ont pas de DOM : rien à fournir.
const noop = () => {};
if (typeof Element !== "undefined") {
  const element = Element.prototype as unknown as Record<string, unknown>;
  for (const name of ["scrollIntoView", "scrollBy", "scrollTo"]) {
    if (typeof element[name] !== "function") element[name] = noop;
  }
}
if (typeof window !== "undefined") {
  window.scrollTo = noop as typeof window.scrollTo;
  window.scrollBy = noop as typeof window.scrollBy;
}
