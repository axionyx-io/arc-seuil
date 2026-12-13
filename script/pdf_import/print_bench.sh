#!/bin/sh
# Banc de fidélité de l'import PDF (V2 point 16, P3) : imprime chaque HTML connu de spec/fixtures/pdf_import/src en PDF
# par le Chromium de l'image de test (« imprimer en PDF », sans en-tête ni pied du navigateur), à côté de sa source. Les
# PDF sont versionnés ; la vérité est le HTML lui-même (app/frontend/lib/pdf_import/bench.spec.ts). À relancer après toute
# modification d'un HTML :  docker compose run --rm -u $(id -u):$(id -g) -e HOME=/tmp web script/pdf_import/print_bench.sh
# [nom…] (sans argument : tous ; avec : seulement ces sources, ex. 12_plaquette_accueil, pour ne pas réimprimer les autres).
set -eu
CHROME=$(ls -d "$PLAYWRIGHT_BROWSERS_PATH"/chromium-*/chrome-linux*/chrome | head -1)
DIR=$(pwd)/spec/fixtures/pdf_import
if [ $# -gt 0 ]; then set -- $(for n in "$@"; do echo "$DIR/src/$n.html"; done); else set -- "$DIR"/src/*.html; fi
for src in "$@"; do
  out="$DIR/$(basename "$src" .html).pdf"
  "$CHROME" --headless --no-sandbox --disable-gpu --no-pdf-header-footer --print-to-pdf="$out" "file://$src" 2>/dev/null
  echo "$(basename "$out")"
done
