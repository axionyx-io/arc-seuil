// Libellé d'un refus nommé par le serveur (V2 point 15, 422 de la fiche du site) : « Texte d'accueil (FR) ». Revue de code
// sr-m1 (tranchée par Axionyx le 08/12 09h04) : un refus SANS langue donne le libellé du champ seul, jamais une exception
// qui, levée dans le catch de l'enregistrement, masquerait l'erreur elle-même.
export function refusalLabel(fieldLabel: string, locale?: string | null): string {
  return locale ? `${fieldLabel} (${locale.toUpperCase()})` : fieldLabel;
}
