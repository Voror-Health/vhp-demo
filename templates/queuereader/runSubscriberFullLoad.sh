#!/bin/bash
# Queues a service's whole record to (re)populate subscriber databases: the queue reader's SubscriberFullLoad command
# (Main.java: SubscriberFullLoad <service id> <reason> <bulk: true|false> <subscriber>...).
# demo3's copy passed "db_subscriber:demo_compass <service id> reason 1", which the reader takes as a config id and
# answers with its usage line, and its service id is not in Dev-Populate.sql. This one takes the service id.
#   sudo ./runSubscriberFullLoad.sh <service id> [subscriber config name...]     (default: demo_compass)
# Service ids: SELECT id, name, local_id FROM admin.service;
. "$(dirname "$0")/qr-env.sh"
if [ -z "${1:-}" ]; then
    echo "Usage: runSubscriberFullLoad.sh <service id> [subscriber config name...]   (default demo_compass)"
    exit 1
fi
SERVICE=$1; shift
[ $# -gt 0 ] || set -- demo_compass
qr_java -Xmx250m "${JAVA_OPTS[@]}" -jar "$QR_JAR" SubscriberFullLoad "$SERVICE" "runSubscriberFullLoad.sh" false "$@"
