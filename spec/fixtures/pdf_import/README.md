# Banc de fidélité de l'import PDF (V2 point 16, P3)

- `src/*.html` : vérités connues ; `NN_*.pdf` : les mêmes, imprimées par le Chromium de l'image de test
  (`script/pdf_import/print_bench.sh`). Aucun document client : textes écrits pour le banc (Acme SA).
- `01` à `08` : les 8 cas du plan (titres, 2 colonnes, tableau tracé, tableau sans traits, images, listes imbriquées,
  couleurs et alignements, plusieurs pages avec en-tête et pied répétés et mot coupé).
- `10_reglement_interieur`, `11_consignes_securite`, `12_plaquette_accueil` : documents réalistes « marketing » de la
  démonstration (décision du 08/12 03h21 ; le 3e demandé par la revue pi-M3).
- `90_scanne` : une page faite d'une seule image (refus « image numérisée », pas d'OCR).
- `91_piege_js` : PDF écrit à la main avec une action JavaScript à l'ouverture (OpenAction, /AA, arbre des noms) : le
  texte est repris, rien ne s'exécute (pdf.js sans visionneur ni bac à sable de scripts).
- `92_mixte`, `93_bombe_image`, `94_mot_de_passe`, `95_tronque`, `96_corrompu` : PDF pièges de la revue (pi-M1, pi-M2,
  pi-M4), produits par `script/pdf_import/make_traps.py` (page scannée signalée et non reprise ; image géante jamais
  décodée ; « protégé par mot de passe » ; « incomplet ou endommagé » ; corrompu refusé ou repris à l'identique).
