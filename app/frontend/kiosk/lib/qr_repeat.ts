// Relectures d'un même QR par la caméra : la caméra lit le code tenu devant elle
// plusieurs fois par seconde. Un contenu identique au précédent n'est transmis qu'après REPEAT_MS sans l'avoir revu
// (fenêtre glissante : tant que le code reste devant la caméra, il n'est lu qu'une fois) ; un contenu DIFFÉRENT est
// transmis aussitôt. Ainsi un QR refusé (inconnu, déjà utilisé, échu) ne relance pas la même demande en boucle, ne
// remplace pas le message du refus et n'épuise pas la limite de débit de la tablette (10 par minute).
export const REPEAT_MS = 3000;

export function repeatFilter(now: () => number = () => Date.now(), windowMs: number = REPEAT_MS) {
  let last: string | null = null;
  let seenAt = Number.NEGATIVE_INFINITY;
  return (value: string): boolean => {
    const at = now();
    const repeated = value === last && at - seenAt < windowMs;
    last = value;
    seenAt = at;
    return !repeated;
  };
}
