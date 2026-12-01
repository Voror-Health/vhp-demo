#!/bin/bash
# demo3's dumpRawDataForSubscriberId.sh: the raw source data behind one subscriber (Compass) row.
#   sudo ./dumpRawDataForSubscriberId.sh <subscriber config name, e.g. demo_compass> <subscriber id>
. "$(dirname "$0")/qr-env.sh"
[ $# -eq 2 ] || { echo "Usage: dumpRawDataForSubscriberId.sh <subscriber config name> <subscriber id>"; exit 1; }
qr_java -Xmx100m "${JAVA_OPTS[@]}" -jar "$QR_JAR" dumpRawDataForSubscriberId "$1" "$2"
