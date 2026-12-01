#!/bin/bash
# demo3's dumpRawDataForResourceId.sh: the raw source data behind one FHIR resource.
#   sudo ./dumpRawDataForResourceId.sh <resource type> <resource id>
. "$(dirname "$0")/qr-env.sh"
[ $# -eq 2 ] || { echo "Usage: dumpRawDataForResourceId.sh <resource type> <resource id>"; exit 1; }
qr_java -Xmx100m "${JAVA_OPTS[@]}" -jar "$QR_JAR" dumpRawDataForResourceId "$1" "$2"
