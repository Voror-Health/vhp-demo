#!/bin/bash
# demo3's tidyFiles.sh and crashcleanup.sh for this box: the readers' heap dumps and JVM crash logs land in their
# working folder (/opt/queuereader). Their logs are in the journal (journalctl -u vhp-queuereader@<config>).
#   sudo ./tidyFiles.sh
. "$(dirname "$0")/qr-env.sh"
echo "tidying up queue reader files in $QR_HOME"
find "$QR_HOME" -maxdepth 1 -type f \( -name '*.hprof' -o -name 'hs_err_pid*' \) -print -delete
echo -e "\e[92mQueue reader files tidied up\e[0m"
