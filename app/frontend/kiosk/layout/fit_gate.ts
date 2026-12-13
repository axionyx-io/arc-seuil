// Resserrement en attente (KioskFrame, data-density) et mesure des garde-fous (design/bridge.ts) : la mesure applique
// d'abord tout resserrement programmé, quelle que soit la voie qui l'a déclenchée (image ou repli). L'ordre « resserré
// puis mesuré » tient à une cause, jamais à une durée (revue Axionyx kd-m1 de 25983ae5, Axionyx 08/12 15h48).
const pending = new Set<() => void>();

// KioskFrame : un resserrement est programmé (rAF ou repli) ; `run` l'applique et se retire lui-même.
export function fitScheduled(run: () => void): void {
  pending.add(run);
}
export function fitSettled(run: () => void): void {
  pending.delete(run);
}
// Applique aussitôt (synchrone) tout resserrement encore en attente, avant une mesure. Un resserrement qui lève ne prive
// jamais la tablette simulée de sa mesure (revue Axionyx kd-m3) : il est retiré, l'erreur est signalée sans
// interrompre (reportError : console du navigateur), et la mesure suit sur la mise en page telle qu'elle est.
export function flushPendingFits(): void {
  for (const run of [...pending]) {
    try {
      run();
    } catch (error) {
      pending.delete(run);
      globalThis.reportError?.(error);
    }
  }
}
