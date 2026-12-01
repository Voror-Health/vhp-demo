#!/bin/bash
# demo3's restartAll.sh, for the readers this box runs (/etc/vhp/layout.env QUEUE_READERS).
#   sudo ./restartAll.sh [quiet|loud]
. "$(dirname "$0")/qr-env.sh"
QUIET_MODE=${1:-loud}
[ "$QUIET_MODE" = quiet ] || [ "$QUIET_MODE" = loud ] || { echo "Usage: restartAll.sh <quiet/loud>"; exit 1; }
for q in ${QUEUE_READERS:-}; do "$QR_HOME/restart.sh" "$q" "$QUIET_MODE" nolog; done
echo -e "\e[92mRestart files ($QUIET_MODE) written for: ${QUEUE_READERS:-(none)}\e[0m"
