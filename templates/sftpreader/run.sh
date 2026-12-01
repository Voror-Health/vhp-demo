#!/bin/bash
# SFTP Reader stand-alone launch script (from demo3's /opt/sftpreader/run.sh; installed by vhp-demo/install.sh,
# phase apps, into /opt/sftpreader).
#
#   sudo ./run.sh <instance>                  run the reader for an instance (as demo3's runEmis.sh etc. did)
#   sudo ./run.sh <instance> <command> ...    one of the command-line utilities (DecryptGpg, CheckForBulks, ...)
#
# On this box each instance already runs as a WAR in Tomcat (vhp-sftpreader#<instance>). Running the jar for the same
# instance as well would process its feed twice, so the script refuses while that WAR is deployed and Tomcat is
# running. The utilities are allowed. It runs Java as the tomcat user, so the files it writes stay usable by the WAR.
# Sources /opt/setenv.sh for JAVA_HOME and the config DB (CONFIG_JDBC_*); everything else comes from the config table.
set -euo pipefail

if [ -f /opt/setenv.sh ]; then
  . /opt/setenv.sh
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JAR="${SCRIPT_DIR}/sftpreader.jar"
INSTANCE="${1:-}"
TOMCAT_HOME="${TOMCAT_HOME:-/opt/tomcat}"

if [ -z "${INSTANCE}" ]; then
  echo "Usage: $0 <instance> [<command> ...]"
  exit 1
fi
if [ -z "${JAVA_HOME:-}" ]; then
  echo "ERROR: JAVA_HOME is not set (/opt/setenv.sh)."
  exit 1
fi
if [ -z "${CONFIG_JDBC_URL:-}" ]; then
  echo "ERROR: CONFIG_JDBC_URL is not set (/opt/setenv.sh reads /etc/vhp/config-db.env; run as root)."
  exit 1
fi
if [ $# -eq 1 ] && [ -f "${TOMCAT_HOME}/webapps/vhp-sftpreader#${INSTANCE}.war" ] && systemctl is-active --quiet tomcat; then
  echo "ERROR: instance ${INSTANCE} already runs in Tomcat (webapps/vhp-sftpreader#${INSTANCE}.war); the jar would"
  echo "       process the same feed a second time. Either remove that WAR (Tomcat undeploys it) and run this again,"
  echo "       or run a utility: $0 ${INSTANCE} <command> ..."
  exit 1
fi

JAVA=("${JAVA_HOME}/bin/java" -Xmx750m -XX:+UseG1GC -XX:-OmitStackTraceInFastThrow -XX:+CrashOnOutOfMemoryError
      -DINSTANCE_NAME="${INSTANCE}" -jar "${JAR}" "$@")
if [ "$(id -u)" = 0 ]; then
  # runuser without --login keeps the exported CONFIG_JDBC_* (never put the password on a command line).
  exec runuser -u tomcat -- "${JAVA[@]}"
fi
exec "${JAVA[@]}"
