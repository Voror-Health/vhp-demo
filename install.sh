#!/usr/bin/env bash
# Builds a VHP test system on one Ubuntu 24.04 host: MySQL 8.4, RabbitMQ, Casdoor, Tomcat 11 on Java 21, nginx with
# TLS, and the VHP releases (DataSteward, messaging API, SFTP Reader, queue readers, DDS UI, Information Model),
# configured for one test organisation (EMIS99). See README.md, then SAMPLE-RUN.md to push files through it.
#
#   sudo ./install.sh [--setup] [--env test-system.env] [--only PHASE[,PHASE...]] [--from PHASE] [--list]
#
# The first run asks for the host name and passwords (lib/setup.sh; --setup asks again before the first install).
# Every phase is safe to run again: it keeps the secrets, skips SQL already loaded and rewrites the config rows.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib/common.sh"
. "$HERE/lib/setup.sh"

PHASES=(preflight packages tls mysql rabbitmq casdoor tomcat releases schemas config seed apps verify baseline testdata)

ENV_FILE=$HERE/test-system.env
ONLY=""; FROM=""; SETUP=""
while [ $# -gt 0 ]; do
    case "$1" in
        --env)  ENV_FILE=$2; shift 2 ;;
        --only) ONLY=$2; shift 2 ;;
        --from) FROM=$2; shift 2 ;;
        --setup) SETUP=1; shift ;;
        --list) printf '%s\n' "${PHASES[@]}"; exit 0 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) die "unknown argument $1 (see --help)" ;;
    esac
done

[ "$(id -u)" = 0 ] || die "run as root (sudo)"
if [ -n "$SETUP" ] || [ ! -f "$ENV_FILE" ]; then setup_menu "$ENV_FILE"; fi
set -a; . "$ENV_FILE"; set +a
require_vars VHP_HOSTNAME REL_LIBRARIES REL_DATASTEWARD REL_DDS_UI REL_SFTPREADER REL_INFORMATION_MODEL \
             REL_MESSAGING_API REL_QUEUEREADER VHP_DATA_DIR EMIS_ODS_CODE
if [ -n "${POPULATE_SQL:-}" ]; then
    # Populate mode (README "Populate mode"). With CASDOOR_EXPORT, demo3's Casdoor and secrets as they are.
    if [ -n "${CASDOOR_EXPORT:-}" ]; then require_vars CASDOOR_USER_PASSWORD; fi
else
    require_vars EMIS_INTERFACE_TYPE_NAME ADMIN_USER ADMIN_EMAIL
fi
export CASDOOR_URL="https://$VHP_HOSTNAME:8443"
export APP_URL="https://$VHP_HOSTNAME"

selected() {
    local p=$1
    if [ -n "$ONLY" ]; then [[ ",$ONLY," == *",$p,"* ]]; return; fi
    if [ -n "$FROM" ]; then
        local q
        for q in "${PHASES[@]}"; do
            [ "$q" = "$FROM" ] && STARTED=1
            [ "$q" = "$p" ] && { [ -n "${STARTED:-}" ]; return; }
        done
    fi
    return 0
}

for p in "${PHASES[@]}"; do
    [ -f "$HERE/phases/$p.sh" ] || die "missing phases/$p.sh"
done
for p in ${ONLY//,/ } $FROM; do
    [[ " ${PHASES[*]} " == *" $p "* ]] || die "unknown phase $p (try --list)"
done

STARTED=""
for p in "${PHASES[@]}"; do
    selected "$p" || continue
    [ "$p" = preflight ] || load_secrets
    log "=== phase $p"
    . "$HERE/phases/$p.sh"
done
log "Done. Next: $HERE/SAMPLE-RUN.md"
