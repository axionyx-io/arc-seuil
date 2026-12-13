# ADR-0031 — Publication de la configuration du kiosque (enregistrer n'est pas publier)

- Statut : proposed (02/12/2026, V2 point 18)
- Exigences : V2-18 (E1 à E5, P6, P7, cahier des charges de la V2 §C18), Q12 (la publication couvre tout ce que la tablette affiche),
  A2 (jamais de mise à jour pendant un parcours visiteur), décision G1 (un seul modèle de publication)
- Contrat entre lots : contrat du jumeau et de la publication (parts `appearance`, `journeys`, `texts`)

## Contexte

Jusqu'à la 1.0, tout enregistrement dans l'administration (thème, parcours, textes) partait sur les tablettes au
battement suivant (30 s). Axionyx (02/12) : « c'est pas enregistrer puis ça met à jour la tablette immédiatement … mettre
à jour maintenant, dans dix minutes … ce soir à 20 h où il n'y a personne … un système intelligent ». Le serveur validait
en plus une arrivée sur la configuration **courante** : une modification tombée pendant qu'un visiteur signait pouvait
refuser son parcours.

## Décision

1. **Le brouillon vit dans les tables de chaque lot** ; « Enregistrer » n'écrit que là.
2. **Une publication est un instantané immuable** `kiosk_releases`, par **entité × site** : chaque lot déclare une
   « part » (`KioskPublication.register(:clé, Part)` avec `snapshot`, `serve`, `check`) ; « Publier » fige toutes les parts
   après leur contrôle. Le JSON est canonique (clés triées), son empreinte SHA-256 est gardée.
3. **Un seul planificateur** : `publish_at` (maintenant, dans N minutes, ou date et heure du site). La **version
   effective** est calculée à chaque lecture (la plus récente non annulée dont l'heure est passée) : aucune tablette
   n'attend une tâche. `KioskReleaseTickJob` (chaque minute) ne fait que les états et le journal.
4. **Garanties portées par la base** : au plus une version programmée par entité et site (colonne générée + index
   unique) ; instantané, empreinte, portée, numéro et auteur immuables (trigger `kiosk_releases_immutable`) ; l'heure ne
   change que tant que la version est programmée.
5. **Jamais au milieu d'un visiteur**, trois verrous :
   - **tablette** : une nouvelle version ne s'applique qu'au repos (accueil, aucune entité choisie sur un accueil
     partagé, langue par défaut, aucun toucher depuis 20 s), fichiers chargés avant la bascule ; un échec garde
     l'ancienne version, est remonté au serveur et réessayé après 60 s ;
   - **serveur** : la tablette renvoie la version qu'elle affiche (en-tête `X-Seuil-Release`) ; elle est retenue si elle
     est effective, ou la précédente remplacée depuis **moins de 30 minutes** ; sinon la version effective ;
   - **téléphone du visiteur (KIO-14)** et aperçu : gardent leur version jusqu'à la fin.
6. **État par tablette** : le battement remonte l'empreinte affichée, « visiteur en cours » et l'échec de chargement
   (colonnes de `kiosks`, aucune donnée de visiteur) ; l'administration en tire « à jour », « en attente : visiteur en
   cours », « hors ligne : appliquée au retour », « échec de chargement : ancienne version gardée ».
7. **Droits** : la permission existante `settings.manage` (sites, kiosques, champs, règlements) édite et publie ; aucune
   permission nouvelle, aucun rôle modifié.
8. **Journal** : `kiosk_release.scheduled`, `.rescheduled`, `.cancelled`, `.published` (origine : maintenant ou à son
   heure ; acteur technique `kiosk_release_schedule` pour une version programmée arrivée à son heure).
9. **Transition** : une part non branchée est lue en direct (comportement 1.0) **en développement seulement** ; aucun
   lot 14 ou 15 n'est fusionné sans être branché (décision G1).

## Conséquences

- Une nouvelle table métier (`tenant_id`, `TenantScoped`, constructeur d'isolation) et 5 colonnes sur `kiosks`.
- Le trigger entre dans la liste vérifiée par la restauration (`Seuil::StructureTriggers`, `bin/restore-check`).
- La version précédente reste acceptée 30 min : une arrivée faite sur l'ancienne version est valide pendant ce délai,
  c'est voulu (le visiteur a vu et signé l'ancienne).
- Le jumeau de tablette du Studio (`/kiosk/design/:token`, iframe de même origine) est la **seule** route encadrable
  (`frame-ancestors 'self'`), dérogation acceptée le 02/12 à 17h07, prouvée par une spec dédiée et citée au
  `/security-review`. Toutes les autres pages gardent `frame-ancestors 'none'`.
- **Exception assumée** (décision du 07/12/2026, 20h39, geste F) : une mise en page publiée **avant le moteur de
  gabarits (lot F)**, reconnue à ses zones de départ exactes de G, est servie avec les zones de F dès la mise en service,
  sans « Publier » (`KioskLayoutDocument.upgrade_legacy`, lecture seule, jamais écrit). Pourquoi : G ne rendait aucune
  mise en page, donc l'arrivée de F change l'aspect de ces versions de toute façon ; sans cette reprise, Plein écran
  paysage masquerait les langues et Empilé n'aurait pas de bandeau. Toute autre mise en page suit la règle.
  Conséquence (revue f2-m1, 07/12) : l'instantané publié et son empreinte ne changent pas ; le brouillon lu par le
  Studio, lui, porte les zones de F, et le Studio peut donc dire « Brouillon modifié — non publié » sur ces sites jusqu'au
  prochain « Publier », sans geste de l'administrateur.
