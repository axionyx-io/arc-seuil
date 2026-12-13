# shellcheck shell=bash
# Décalage de ports d'un worktree (SEUIL_WEB_PORT de .env : 3400 → 0, 3500 → 1…), d'où bin/ci-fresh (10.250.200+N) et
# bin/restore-check (10.250.228+N) tirent un sous-réseau propre (revue 838eef3) : un port qui n'est pas 3400 + un
# multiple de 100, ou un décalage au-delà de 27 (200..227 et 228..255 ne se chevauchent pas ; seuil-v67-wip4 = 27),
# retomberait sur le sous-réseau d'un autre worktree. Refusé, sauf si le sous-réseau est donné explicitement ($1 non vide).
seuil_port_offset() {
  local explicit="${1:-}" port
  port=$(sed -n 's/^SEUIL_WEB_PORT=//p' .env | tail -1)
  port=${port:-3400}
  if [ -n "$explicit" ]; then
    echo 0
    return 0
  fi
  if ! [[ "$port" =~ ^[0-9]+$ ]] || [ "$port" -lt 3400 ] || [ $(((port - 3400) % 100)) -ne 0 ] || [ $(((port - 3400) / 100)) -gt 27 ]; then
    echo "SEUIL_WEB_PORT=$port : attendu 3400 + un multiple de 100, décalage 0 à 27 (ou sous-réseau explicite)" >&2
    return 1
  fi
  echo $(((port - 3400) / 100))
}
