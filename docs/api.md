# Guide de l'API publique d'Arc Seuil

L'API publique sert aux outils de l'entreprise qui lisent Arc Seuil : l'intranet qui annonce les visites
d'entreprise (INT-05), un tableau de bord, un script d'inventaire des sites. Elle est **en lecture seule** dans la
version 1.0. La description complète et à jour est la description OpenAPI 3, générée depuis les tests et vérifiée
par l'intégration continue :

- `GET /api-docs/v1/openapi.yaml` : description OpenAPI (fichier source : `swagger/v1/openapi.yaml`) ;
- `/api/docs` : la même description, consultable dans le navigateur.

Les exemples utilisent l'entité fictive Acme SA et l'adresse `https://seuil.acme.example`.

## Jetons

Chaque jeton appartient à **une entité** et ne voit que ses données : une entité ne lit jamais une autre entité par
l'API, même sur un site partagé. Le jeton est montré **une seule fois** à sa création ; Arc Seuil n'en garde que
l'empreinte. Portée `read` pour toutes les routes de la version 1.0 (`write` est réservée aux versions suivantes).

Sur le serveur, dans le dossier d'Arc Seuil (Community) :

```bash
# émettre (expiration facultative, à la fin du jour indiqué)
docker compose exec web bin/rails "seuil:api_tokens:issue[acme,Intranet,read,2027-11-01]"
# lister (nom, portée, état, dernière utilisation ; jamais le jeton)
docker compose exec web bin/rails "seuil:api_tokens:list[acme]"
# révoquer par son nom
docker compose exec web bin/rails "seuil:api_tokens:revoke[acme,Intranet]"
```

L'émission et la révocation sont inscrites au journal d'audit de l'entité (« api_token.issued »,
« api_token.revoked », acteur « console »). Donnez un nom par outil appelant (« Intranet », « Tableau de bord ») :
vous pourrez révoquer l'un sans couper les autres. Rangez le jeton dans le coffre de l'outil appelant, jamais dans
un dépôt de code.

## Appeler l'API

Le jeton se passe dans l'en-tête `Authorization`, en HTTPS seulement :

```bash
curl -s https://seuil.acme.example/api/v1/ping -H "Authorization: Bearer $SEUIL_TOKEN"
```

| Route | Rend | Portée |
|---|---|---|
| `GET /api/v1/ping` | le produit, sa version (`Seuil::VERSION`, celle du CHANGELOG, par exemple `1.0.0-rc.1`), l'entité et le nom du jeton, l'heure du serveur : pour vérifier un raccordement | toute |
| `GET /api/v1/sites` | les sites de l'entité : `public_id`, nom, adresse, fuseau horaire, partagé ou non | `read` |
| `GET /api/v1/sites/{public_id}` | un site de l'entité ; 404 pour un site inconnu ou d'une autre entité | `read` |
| `GET /api/v1/announcements` | les visites « à annoncer » des 30 prochains jours (INT-05) : titre, date, site, entreprise visiteuse, équipes concernées (VIS-12) ; noms des visiteurs seulement si l'entité l'a activé | `read` |
| `GET /api/v1/announcements.rss` | les mêmes annonces en RSS 2.0, pour un intranet qui lit des flux | `read` |

Les identifiants sont toujours des `public_id` (jamais un numéro séquentiel). Les dates sont en ISO 8601 avec fuseau.

## Réponses d'erreur

| Statut | Corps | Cause |
|---|---|---|
| 401 | `{"error":"unauthorized"}` | jeton absent, inconnu, révoqué ou expiré, ou entité désactivée |
| 403 | `{"error":"insufficient_scope","required":"read"}` | le jeton n'a pas la portée demandée |
| 404 | `{"error":"not_found"}` | ressource inconnue ou d'une autre entité (les deux cas sont indiscernables) |
| 429 | `{"error":"too_many_requests","retry_after":60}` | plus de **300 requêtes par minute** pour ce jeton : attendre le délai de l'en-tête `Retry-After` (secondes) |

## Webhooks (INT-08)

L'administrateur de l'entité déclare ses points de terminaison dans **Administration → Webhooks** : une URL HTTPS et
les événements à recevoir. Le **secret de signature** n'est montré qu'une fois, à la création (ou au renouvellement).
Événements : `visit.created`, `visit.updated`, `visit.cancelled`, `check_in.arrived`, `check_in.left`.
Une **série de visites** (VIS-06) crée d'un coup ses occurrences des 90 prochains jours : prévoyez une rafale de
`visit.created` (jusqu'à 90 par point de terminaison) à sa création, puis une livraison par jour quand la série se
prolonge (tâche de nuit).

Chaque événement est un `POST` JSON, sans donnée personnelle (identifiants publics, horodatages, statuts). L'API
publique ne permet pas aujourd'hui de relire une visite ni un passage : elle ne donne que les sites et les visites à
annoncer (tableau ci-dessus). Un webhook dit donc *quoi* et *quand* ; le détail se consulte dans le back-office.

Dans **Administration → Webhooks**, « Vérifier la signature » construit, avec le même code que les livraisons, l'envoi
signé d'un événement d'essai `ping` (sans donnée, rien ne part sur le réseau), le vérifie selon la recette ci-dessous et
affiche le verdict, la cible signée, les en-têtes et le corps brut : de quoi comparer avec ce que reçoit votre récepteur.

```json
{ "id": "01936b2e-…", "event": "check_in.arrived", "occurred_at": "2026-11-13T09:30:00Z", "tenant": "01936a…",
  "data": { "check_in": { "id": "…", "visit": "…", "site": "…", "origin": "kiosk", "arrived_at": "…", "left_at": null } } }
```

En-têtes : `X-Seuil-Event`, `X-Seuil-Delivery` (identifiant unique : ignorez un doublon), `X-Seuil-Timestamp` (secondes
UNIX) et `X-Seuil-Signature` = `sha256=` + HMAC-SHA256 (secret) de `horodatage.POST.cible.corps`, où **cible** est la
cible de requête complète reçue : le chemin **et** la query, telle qu'Arc Seuil l'a envoyée (`/seuil?token=abc` pour
l'URL `https://hooks.example/seuil?token=abc` ; `/` pour une URL sans chemin). La query fait partie de ce qui est
signé : un jeton placé dans l'URL est donc authentifié lui aussi. En Rails, c'est `request.fullpath` (et non
`request.path`, qui retire la query) ; en Node/Express, `req.originalUrl` ; en PHP, `$_SERVER['REQUEST_URI']`. Un
proxy qui réécrit le chemin avant votre application doit être pris en compte (vérifiez sur la cible d'origine).
Vérifiez la signature sur le corps brut, en temps constant, et refusez un horodatage de plus de 5 minutes. Exemple de
récepteur (Rails) :

```ruby
class SeuilWebhooksController < ActionController::API
  def create
    timestamp = request.headers["X-Seuil-Timestamp"].to_s
    signature = request.headers["X-Seuil-Signature"].to_s
    expected = "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", ENV.fetch("SEUIL_WEBHOOK_SECRET"),
                                                   "#{timestamp}.POST.#{request.fullpath}.#{request.raw_post}")
    fresh = (Time.now.to_i - timestamp.to_i).abs <= 300
    return head :unauthorized unless fresh && ActiveSupport::SecurityUtils.secure_compare(expected, signature)

    SeuilEventJob.perform_later(request.headers["X-Seuil-Delivery"], JSON.parse(request.raw_post)) # ignorez un doublon
    head :no_content
  end
end
```

Répondez 2xx rapidement. Un délai, une coupure, un 408, un 429 ou un 5xx sont repris (8 essais, délais croissants) ;
un autre refus ou une redirection (jamais suivie) arrête la livraison, visible dans l'écran et le journal d'audit ; la
raison d'une reprise en cours (`http_503`…) s'affiche aussi. Un point de terminaison désactivé pendant les reprises arrête
ses livraisons en attente (`endpoint_disabled`).
Garde : l'adresse de l'URL est vérifiée à l'enregistrement et à chaque envoi ; jamais le serveur lui-même, une adresse de
lien local (métadonnées d'hébergeur), réservée ou non routable, y compris sous une forme IPv6 (`::ffff:…`, NAT64). Les
adresses **privées** (10/8, 172.16/12, 192.168/16, fc00::/7) sont refusées par défaut ; une installation Community qui
appelle son intranet pose `SEUIL_WEBHOOKS_ALLOW_PRIVATE=true`, ou liste l'hôte dans `SEUIL_WEBHOOKS_ALLOWED_HOSTS` (qui
restreint aussi les hôtes autorisés). En édition Cloud, jamais.

## Bonnes pratiques

- Un intranet lit les annonces au plus toutes les 5 minutes ; elles changent rarement plus souvent.
- Ne journalisez pas le corps des réponses dans l'outil appelant : les annonces peuvent contenir des noms de
  visiteurs quand l'entité l'a choisi.
- Fixez une expiration aux jetons d'essai ; révoquez tout jeton dont l'outil est retiré.
- Le débit, la portée et l'entité sont vérifiés par le serveur à chaque appel ; rien ne dépend du client.
