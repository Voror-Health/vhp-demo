#!/usr/bin/env bash
# Takes the baseline that tools/reset-pipeline.sh resets to: a dump of every table of the demo databases and a
# manifest of their fingerprints (lib/baseline.sh). Take it while the box is in the state you want to return to:
# installed and configured, no sample processed. The install does this once (phase baseline).
#
#   sudo ./tools/baseline.sh [--env FILE] [--force]
#
# It stops Tomcat and the queue readers while it dumps (so the snapshot is consistent) and starts them afterwards.
# The baseline covers the reset databases and the config databases (RESET_DATABASES, CONFIG_DATABASES).
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/lib/common.sh"

ENV_FILE=$HERE/test-system.env; FORCE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --env) ENV_FILE=$2; shift 2 ;;
        --force) FORCE=1; shift ;;
        -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
        *) die "unknown argument $1" ;;
    esac
done
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
if [ -f "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi
. "$HERE/lib/baseline.sh"
for c in mysql mysqldump zstd join; do command -v "$c" >/dev/null || die "$c is not installed"; done

if [ -f "$BASELINE_DIR/manifest.tsv" ] && [ -z "$FORCE" ]; then
    die "a baseline from $(cat "$BASELINE_DIR/taken_at") exists in $BASELINE_DIR; --force replaces it"
fi
log "Stopping writers: $RESET_SERVICES"
stop_writers
trap start_writers EXIT
log "Taking the baseline"
# shellcheck disable=SC2086
take_baseline $RESET_DATABASES $CONFIG_DATABASES
