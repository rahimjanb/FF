#!/usr/bin/env bash
# Backup on the club's server, run daily by cron (docs/OPERATIONS.md, sections 4 and 8): a database dump (pg_dump -Fc)
# and the media files (banners, food photos), checked and kept for BACKUP_KEEP_DAYS days (14 by default).
# The copies hold personal and biometric data: the folder is readable by its owner only. Copy them off the server too.
set -euo pipefail
INFRA=$(cd "$(dirname "$0")/.." && pwd)
OUT=${BACKUP_DIR:-/var/backups/fitness-formulasi}
KEEP_DAYS=${BACKUP_KEEP_DAYS:-14}
STAMP=$(date +%Y%m%d_%H%M)
compose() { docker compose -f "$INFRA/docker-compose.yml" "$@"; }

umask 077
mkdir -p "$OUT"

# Database: the container knows its own user and database name.
compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$OUT/ff_$STAMP.dump.part"
compose exec -T postgres pg_restore --list < "$OUT/ff_$STAMP.dump.part" > /dev/null   # readable archive
mv "$OUT/ff_$STAMP.dump.part" "$OUT/ff_$STAMP.dump"

# Media files from the API's volume.
compose --profile api exec -T api tar czf - -C /data media > "$OUT/ff_media_$STAMP.tgz.part"
gzip -t "$OUT/ff_media_$STAMP.tgz.part"
mv "$OUT/ff_media_$STAMP.tgz.part" "$OUT/ff_media_$STAMP.tgz"

find "$OUT" -maxdepth 1 -name 'ff_*' -mtime +"$KEEP_DAYS" -delete
echo "$(date '+%F %T') backup ok: ff_$STAMP.dump ($(du -h "$OUT/ff_$STAMP.dump" | cut -f1)), ff_media_$STAMP.tgz ($(du -h "$OUT/ff_media_$STAMP.tgz" | cut -f1))"
