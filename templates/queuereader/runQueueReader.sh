#!/bin/bash
# demo3's runQueueReader.sh, in the foreground and without the Slack alerts. On this box each reader runs as a systemd
# unit (vhp-queuereader@<config>; systemctl and journalctl -u for those). This is for running a reader by hand, so it
# refuses while that reader's unit is running (two consumers on one queue would split its messages between them).
#   sudo ./runQueueReader.sh <config> [max heap, e.g. 2g]
# The heap defaults to the unit's (QR_HEAP: 2g for inbound readers, 1g for transform, 512m for the others).
. "$(dirname "$0")/qr-env.sh"
if [ -z "${1:-}" ]; then
    echo "Usage: runQueueReader.sh <config> [max heap, e.g. 2g]   (this box: ${QUEUE_READERS:-see /etc/vhp/layout.env})"
    exit 1
fi
if systemctl is-active --quiet "vhp-queuereader@$1"; then
    echo "ERROR: vhp-queuereader@$1 is running. Stop it first (systemctl stop vhp-queuereader@$1), or follow it with"
    echo "       journalctl -fu vhp-queuereader@$1"
    exit 1
fi
XMX=${2:-$(systemctl show -p Environment "vhp-queuereader@$1" | grep -o 'QR_HEAP=[^ ]*' | tail -1 | cut -d= -f2)}
XMX=${XMX:-512m}
qr_java -Xms"$XMX" -Xmx"$XMX" "${JAVA_OPTS[@]}" -jar "$QR_JAR" "$1"
