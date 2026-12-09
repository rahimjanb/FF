#!/usr/bin/env bash
# Deploys this working copy to the club's server (docs/OPERATIONS.md, section 8): builds the admin panel and the
# website here, copies them with the API sources and the compose files, then rebuilds and restarts the containers.
# The server's infrastructure/.env (secrets) is never sent or overwritten; the database and volumes are kept.
#
#   infrastructure/scripts/deploy.sh ff@192.168.9.10
#
# DEPLOY_KEY (default ~/.ssh/ff_deploy), DEPLOY_DIR (default /opt/fitness-formulasi), DEPLOY_PROFILES (default "api proxy").
set -euo pipefail
HOST=${1:?usage: deploy.sh user@host}
KEY=${DEPLOY_KEY:-$HOME/.ssh/ff_deploy}
DIR=${DEPLOY_DIR:-/opt/fitness-formulasi}
PROFILES=${DEPLOY_PROFILES:-api proxy}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SSH=(ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes)
RSYNC=(rsync -az --delete -e "ssh -i $KEY -o IdentitiesOnly=yes -o BatchMode=yes")
cd "$ROOT"

echo "== Building the admin panel and the website"
for app in admin website; do
  (cd "$app" && { [ -d node_modules ] || npm ci --no-audit --no-fund --silent; } && npm run build --silent)
done

echo "== Copying to $HOST:$DIR"
"${SSH[@]}" "$HOST" "test -f '$DIR/infrastructure/.env'" \
  || { echo "No $DIR/infrastructure/.env on the server: create it first (docs/OPERATIONS.md, section 8)." >&2; exit 1; }
"${RSYNC[@]}" --exclude bin/ --exclude obj/ --exclude App_Data/ \
  backend/Dockerfile backend/.dockerignore backend/src "$HOST:$DIR/backend/"
"${RSYNC[@]}" --exclude .env --exclude '*.env.local' \
  infrastructure/docker-compose.yml infrastructure/caddy infrastructure/scripts "$HOST:$DIR/infrastructure/"
"${RSYNC[@]}" admin/dist "$HOST:$DIR/admin/"
"${RSYNC[@]}" website/dist "$HOST:$DIR/website/"
version="$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- backend admin website infrastructure || echo '+changes') $(date '+%F %T')"
"${SSH[@]}" "$HOST" "echo '$version' > '$DIR/DEPLOYED'"

echo "== Rebuilding and restarting"
profile_args=""
for p in $PROFILES; do profile_args+=" --profile $p"; done
"${SSH[@]}" "$HOST" "cd '$DIR/infrastructure' && docker compose$profile_args up -d --build --remove-orphans \
  && { docker compose$profile_args ps --services --status running | grep -qx caddy \
       && docker compose$profile_args exec -T caddy caddy reload --config /etc/caddy/Caddyfile || true; } \
  && docker image prune -f > /dev/null"

echo "== Waiting for the API"
for _ in $(seq 1 30); do
  if "${SSH[@]}" "$HOST" "curl -fsS -m 3 http://127.0.0.1:\${API_PORT:-8080}/health" 2>/dev/null; then
    echo; echo "Deployed: $version"; exit 0
  fi
  sleep 2
done
echo "The API did not answer on /health: see 'docker compose --profile api logs api' on the server." >&2
exit 1
