#!/usr/bin/env bash
# Updates the club's server from the developer's computer (docs/OPERATIONS.md, section 8.2): the server pulls the
# pushed branch from GitHub and rebuilds (infrastructure/scripts/update.sh, which can also be run on the server
# itself). Push your commits first: uncommitted or unpushed changes do not reach the server.
#
#   infrastructure/scripts/deploy.sh ff@192.168.9.10
#
# DEPLOY_KEY (default ~/.ssh/ff_deploy), DEPLOY_DIR (default /opt/fitness-formulasi), DEPLOY_PROFILES (default: chosen
# by update.sh from the server's .env).
set -euo pipefail
HOST=${1:?usage: deploy.sh user@host}
KEY=${DEPLOY_KEY:-$HOME/.ssh/ff_deploy}
DIR=${DEPLOY_DIR:-/opt/fitness-formulasi}
cd "$(dirname "$0")/../.."

branch=$(git rev-parse --abbrev-ref HEAD)
git fetch -q origin "$branch" || true
if ! git diff --quiet HEAD || [ "$(git rev-parse HEAD)" != "$(git rev-parse "origin/$branch" 2>/dev/null || true)" ]; then
  echo "Note: changes not pushed to origin/$branch do not reach the server." >&2
fi
ssh -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes "$HOST" \
  "UPDATE_PROFILES='${DEPLOY_PROFILES:-}' '$DIR/infrastructure/scripts/update.sh'"
