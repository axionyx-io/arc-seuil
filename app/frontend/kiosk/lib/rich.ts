// Contenu riche (V2 point 15) : le HTML vient TOUJOURS de notre rendu serveur (RichText::HtmlRenderer : texte échappé
// puis classes en liste blanche) ; jamais un texte saisi. Le titre d'accueil, l'au revoir et le lieu d'attente se lisent
// dans une ligne (titre, phrase « Merci de patienter : … ») : leurs paragraphes y sont mis bout à bout, séparés par un
// retour à la ligne, sans autre changement (mêmes balises et classes que le rendu serveur).
export function inlineRich(html: string | null | undefined): string | null {
  if (!html) return null;
  const parsed = new DOMParser().parseFromString(html, "text/html");
  const paragraphs = Array.from(parsed.querySelectorAll("p")).map((p) => p.innerHTML);
  if (paragraphs.length === 0) return null;
  return `<span class="rt rt-inline">${paragraphs.join("<br>")}</span>`;
}
