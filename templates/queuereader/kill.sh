#!/bin/bash
# demo3's kill.sh: writes <config>.kill. The queue reader finishes its current message and exits (code 0), and systemd
# leaves it stopped. Start it again with: systemctl start vhp-queuereader@<config>
#   sudo ./kill.sh <config> [nolog]
. "$(dirname "$0")/qr-env.sh"
if [ -z "${1:-}" ]; then
    echo -e "\e[91mMissing config name\e[0m"
    echo "Usage: kill.sh <config>   (this box: ${QUEUE_READERS:-see /etc/vhp/layout.env})"
    exit 1
fi
qr_known "$1" || echo "warning: $1 is not one of this box's readers (${QUEUE_READERS:-})"
qr_signal "$1" kill
[ -n "${2:-}" ] || echo -e "\e[92mKill file for $1 written ($KILL_DIR)\e[0m"
