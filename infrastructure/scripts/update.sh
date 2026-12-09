#!/usr/bin/env bash
# Updates the club's server from git (docs/OPERATIONS.md, section 8.2). Run on the server, in the git checkout:
#
#   /opt/fitness-formulasi/infrastructure/scripts/update.sh
#
# Pulls the branch from GitHub (fast-forward only: changes made on the server are never overwritten), backs up the
# database and media, rebuilds and restarts the containers and waits for the API. infrastructure/.env (secrets) is not
# in git and is never touched; the database and volumes are kept.
# Profiles: "api proxy", plus "tunnel" when .env has CLOUDFLARE_TUNNEL_TOKEN (Cloudflare Tunnel, section 8.5);
# UPDATE_PROFILES overrides them.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
INFRA="$ROOT/infrastructure"
ENV_FILE="$INFRA/.env"
cd "$ROOT"

[ -f "$ENV_FILE" ] || { echo "No $ENV_FILE: create it first (docs/OPERATIONS.md, section 8.1)." >&2; exit 1; }
# Only whether a setting is there is checked; no value is printed.
has() { grep -Eq "$1" "$ENV_FILE"; }

PROFILES=${UPDATE_PROFILES:-}
if [ -z "$PROFILES" ]; then
  PROFILES="api proxy"
  if has '^CLOUDFLARE_TUNNEL_TOKEN=.+'; then PROFILES+=" tunnel"; fi
fi
if [[ " $PROFILES " == *" tunnel "* ]]; then
  has '^CLOUDFLARE_TUNNEL_TOKEN=.+' || { echo "Profile tunnel: set CLOUDFLARE_TUNNEL_TOKEN in .env (section 8.5)." >&2; exit 1; }
  has '^CADDY_SITE_SCHEME=http$' || { echo "Behind Cloudflare Tunnel Caddy must not get its own certificates: set CADDY_SITE_SCHEME=http in .env (section 8.5)." >&2; exit 1; }
  has '^MEDIA_MAX_VIDEO_MB=([1-8]?[0-9]|90)$' || echo "Note: Cloudflare refuses uploads over 100 MB; set MEDIA_MAX_VIDEO_MB=90 in .env (section 8.5)." >&2
fi
profile_args=()
for p in $PROFILES; do profile_args+=(--profile "$p"); done
compose() { docker compose -f "$INFRA/docker-compose.yml" "${profile_args[@]}" "$@"; }

echo "== Pulling $(git rev-parse --abbrev-ref HEAD) from git"
before=$(git rev-parse --short HEAD)
git pull --ff-only
after=$(git rev-parse --short HEAD)
[ "$before" = "$after" ] && echo "Already at $after" || echo "$before -> $after"

# Migrations run when the API starts: a fresh copy first, while the running version still answers.
if compose ps --services --status running 2>/dev/null | grep -qx api; then
  echo "== Backup"
  "$INFRA/scripts/backup.sh"
else
  echo "== Backup skipped: the API is not running yet (first start)"
fi

echo "== Building and restarting ($PROFILES)"
compose up -d --build --remove-orphans
docker image prune -f > /dev/null

echo "== Waiting for the API"
for _ in $(seq 1 60); do
  if curl -fsS -m 3 "http://127.0.0.1:${API_PORT:-8080}/health" > /dev/null 2>&1; then
    echo "$after $(date '+%F %T')" > "$ROOT/DEPLOYED"
    if [[ " $PROFILES " == *" tunnel "* ]]; then
      sleep 5
      if compose logs --since 10m cloudflared 2>&1 | grep -q 'Registered tunnel connection'; then
        echo "Cloudflare Tunnel: connected"
      else
        echo "Cloudflare Tunnel: no connection yet; see: docker compose --profile tunnel logs cloudflared" >&2
      fi
    fi
    compose ps --format '{{.Service}}: {{.Status}}'
    echo "Updated to $after"
    exit 0
  fi
  sleep 2
done
echo "The API did not answer on /health: see 'docker compose --profile api logs api'." >&2
exit 1
