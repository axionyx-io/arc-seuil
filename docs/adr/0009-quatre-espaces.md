# ADR-0009 — Quatre espaces, trois applications Vue, CSP

Statut : proposed · Date : 2026-10-22 · Exigences : CDC §8.2, SECU-02, SECU-05, SECU-09

## Contexte
Le CDC sépare `/kiosk`, `/app`, `/api/v1` et `/visit/:token`, chacun avec sa propre authentification.

## Décision
| Espace | Contrôleur de base | Authentification | Entité |
|---|---|---|---|
| `/kiosk` | `KioskApp::BaseController` | cookie signé HttpOnly limité à `/kiosk`, jeton d'appareil (ADR-0010) | site de la tablette ; entité choisie à l'écran (accueil partagé) via `KioskApp::SiteScope` |
| `/app` | `App::BaseController` | session (ADR-0007), Pundit | choisie en session |
| `/api/v1` | `Api::V1::BaseController` (API only) | `Authorization: Bearer`, jeton d'entité en empreinte, portées | celle du jeton |
| `/visit/:token` | `Guest::BaseController` | lien signé (ADR-0019) | celle du lien |

- Une application Vue par espace (`app/frontend/entrypoints/{kiosk,app,visit}.ts`), chacune avec son layout ;
  le kiosque n'a aucun lien vers `/app` (vérifié par test).
- Contexte serveur → client par attribut `data-context` JSON, minimal (NOT-04).
- CSP stricte : `default-src 'self'`, `script-src 'self' + nonce`, `object-src 'none'`, `frame-ancestors 'none'`,
  `form-action 'self'` ; Vite autorisé en développement seulement. HTTPS + HSTS en production.
- Le module de contrôleurs du kiosque s'appelle `KioskApp` pour ne pas masquer le modèle `Kiosk`.

## Conséquences
Chaque espace a ses tests de requête et figure dans le registre d'isolation par la route.

## Alternatives écartées
Une seule SPA avec routage client par rôle (une faille d'affichage exposerait le back-office au kiosque).
