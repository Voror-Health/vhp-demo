#!/bin/bash
# demo3's restart.sh: writes <config>.restart (loud) or <config>.restart_quiet. The queue reader finishes its current
# message and exits with 1025 / 1026, and systemd starts it again 30 seconds later. Loud and quiet only differed in
# whether demo3 posted to Slack; here both just restart.
#   sudo ./restart.sh <config> [quiet|loud] [log|nolog]
. "$(dirname "$0")/qr-env.sh"
usage() {
    echo "Usage: restart.sh <config> <quiet/loud> <log/nolog>   (this box: ${QUEUE_READERS:-see /etc/vhp/layout.env})"
    exit 1
}
[ -n "${1:-}" ] || { echo -e "\e[91mMissing parameter\e[0m"; usage; }
QUIET_MODE=${2:-loud}
LOG_MODE=${3:-log}
[ "$QUIET_MODE" = quiet ] || [ "$QUIET_MODE" = loud ] || usage
[ "$LOG_MODE" = log ] || [ "$LOG_MODE" = nolog ] || usage
qr_known "$1" || echo "warning: $1 is not one of this box's readers (${QUEUE_READERS:-})"
if [ "$QUIET_MODE" = loud ]; then qr_signal "$1" restart; else qr_signal "$1" restart_quiet; fi
[ "$LOG_MODE" = nolog ] || echo -e "\e[92mRestart file ($QUIET_MODE) for $1 written ($KILL_DIR)\e[0m"
