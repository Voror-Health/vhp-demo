#!/bin/bash
# demo3's killAll.sh, for the readers this box runs (/etc/vhp/layout.env QUEUE_READERS) instead of demo3's fixed list.
#   sudo ./killAll.sh
. "$(dirname "$0")/qr-env.sh"
for q in ${QUEUE_READERS:-}; do "$QR_HOME/kill.sh" "$q" nolog; done
echo -e "\e[92mKill files written for: ${QUEUE_READERS:-(none)}\e[0m"
