#!/usr/bin/env bash
# Puts the demo box back to its baseline (tools/baseline.sh), so the sample files can be run again:
#   * every table in RESET_DATABASES that differs from the baseline is reloaded from it, tables created since are
#     dropped and tables that have gone are recreated (lib/baseline.sh). Nothing relies on a list of tables;
#   * stored and temporary batch files are deleted (RESET_DIRS) and the Vhp* queues purged;
#   * the queue readers' .exit files are removed, and Tomcat and the readers are restarted, which empties the apps'
#     in-memory caches (services, organisations, DataSteward answers, ID maps).
# Kept: Casdoor, and the config and DataSteward databases unless --include-config. The drop folder is kept unless
# --clear-drop, so files left there are picked up again.
#
#   sudo ./tools/reset-pipeline.sh [--env FILE] [--dry-run] [--include-config] [--clear-drop] [--yes]
#
# --dry-run lists the tables that differ from the baseline (what a run has changed) and changes nothing.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/lib/common.sh"

ENV_FILE=$HERE/test-system.env; DRY=""; WITH_CONFIG=""; CLEAR_DROP=""; YES=""
while [ $# -gt 0 ]; do
    case "$1" in
        --env) ENV_FILE=$2; shift 2 ;;
        --dry-run) DRY=1; shift ;;
        --include-config) WITH_CONFIG=1; shift ;;
        --clear-drop) CLEAR_DROP=1; shift ;;
        --yes) YES=1; shift ;;
        -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
        *) die "unknown argument $1" ;;
    esac
done
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
if [ -f "$ENV_FILE" ]; then set -a; . "$ENV_FILE"; set +a; fi
. "$HERE/lib/baseline.sh"
for c in mysql zstd join; do command -v "$c" >/dev/null || die "$c is not installed"; done
[ -f "$BASELINE_DIR/manifest.tsv" ] || die "no baseline in $BASELINE_DIR: take one with tools/baseline.sh while the box is clean"

DBS=$RESET_DATABASES
[ -n "$WITH_CONFIG" ] && DBS="$DBS $CONFIG_DATABASES"
log "Baseline from $(cat "$BASELINE_DIR/taken_at"); comparing $DBS"

if [ -n "$DRY" ]; then
    # shellcheck disable=SC2086
    changes=$(diff_baseline $DBS)
    if [ -z "$changes" ]; then log "No table differs from the baseline"
    else printf '%s\n' "$changes" | awk -F'\t' '{printf "  %-8s %s.%s\n", $1, $2, $3}'
         log "$(wc -l <<<"$changes") table(s) differ"; fi
    exit 0
fi

if [ -z "$YES" ]; then
    read -r -p "Reset $DBS, batch files and queues to the baseline? [y/N] " a
    [ "$a" = y ] || [ "$a" = Y ] || exit 1
fi

log "Stopping writers: $RESET_SERVICES"
stop_writers
trap start_writers EXIT

log "Restoring tables that differ from the baseline"
# shellcheck disable=SC2086
diff_baseline $DBS | restore_tables
# shellcheck disable=SC2086
left=$(diff_baseline $DBS)
[ -z "$left" ] || { printf '%s\n' "$left" >&2; die "these tables still differ from the baseline after the restore"; }

log "Deleting batch files in $RESET_DIRS"
for d in $RESET_DIRS; do if [ -d "$d" ]; then find "$d" -mindepth 1 -delete; fi; done
if [ -n "$CLEAR_DROP" ]; then
    log "Deleting files in $DROP_DIRS"
    for d in $DROP_DIRS; do if [ -d "$d" ]; then find "$d" -mindepth 1 -type f -delete; fi; done
fi
rm -f "$QUEUEREADER_DIR"/*.exit "$QUEUEREADER_DIR"/*.kill "$QUEUEREADER_DIR"/*.restart "$QUEUEREADER_DIR"/*.restart_quiet   # a leftover .kill would stop a reader again

if command -v rabbitmqadmin >/dev/null && [ -f "$RABBITMQADMIN_CONF" ]; then
    log "Purging queues"
    for q in $RESET_QUEUES; do rabbitmqadmin -c "$RABBITMQADMIN_CONF" purge queue name="$q" >/dev/null 2>&1 || warn "could not purge $q"; done
else
    warn "rabbitmqadmin or $RABBITMQADMIN_CONF missing: purge the queues yourself ($RESET_QUEUES)"
fi

log "Starting writers"
trap - EXIT
start_writers
log "Reset done${CLEAR_DROP:+ (drop folder emptied)}."
