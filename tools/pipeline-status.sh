#!/usr/bin/env bash
# One screen of where a batch has got to, stage by stage (SAMPLE-RUN.md "Following a batch").
#   sudo ./tools/pipeline-status.sh            once
#   sudo watch -n 10 ./tools/pipeline-status.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/lib/common.sh"
. "$HERE/lib/baseline.sh"   # DROP_DIRS and RESET_SERVICES: this box's folders and queue readers (/etc/vhp/layout.env)
[ "$(id -u)" = 0 ] || die "run as root (sudo)"

q() { mysql_root -t -e "$1" 2>/dev/null || echo "  (query failed: $1)"; }
count() { mysql_value "SELECT COUNT(*) FROM $1" 2>/dev/null || echo "-"; }

echo "== 1. SFTP Reader: drop folder"
# shellcheck disable=SC2086
find $DROP_DIRS -type f -printf '  %TY-%Tm-%Td %TH:%TM  %10s  %p\n' 2>/dev/null | head -20 || true   # head may close the pipe early
echo "== 2. SFTP Reader: batches"
q "SELECT b.batch_id, b.configuration_id, b.batch_identifier, b.is_complete, b.complete_date,
          (SELECT COUNT(*) FROM sftpreader.batch_split s WHERE s.batch_id = b.batch_id) AS splits,
          (SELECT GROUP_CONCAT(DISTINCT n.was_success) FROM sftpreader.notification_message n WHERE n.batch_id = b.batch_id) AS notified_ok
     FROM sftpreader.batch b ORDER BY b.batch_id DESC LIMIT 10"
echo "== 3. Exchanges and their events (messaging API and queue readers)"
q "SELECT event_desc, COUNT(*) AS n, MAX(timestamp) AS latest FROM audit.exchange_event GROUP BY event_desc ORDER BY latest"
q "SELECT COUNT(*) AS transforms, SUM(ended IS NULL) AS running, SUM(error_xml IS NOT NULL) AS with_errors FROM audit.exchange_transform_audit"
q "SELECT batch_id, LEFT(error_text, 200) AS last_notify_errors FROM sftpreader.notification_message WHERE was_success = 0 ORDER BY notification_message_id DESC LIMIT 3"
echo "== 4. RabbitMQ"
rabbitmqadmin -c /root/.rabbitmqadmin.conf list queues name messages consumers 2>/dev/null | grep -E 'name|Vhp' || true
echo "== 5. Rows: ehr.resource_current $(count ehr.resource_current) | subscriber_id_map_3 $(count subscriber_transform_demo_compass.subscriber_id_map_3) | demo_compass.patient $(count demo_compass.patient) | observation $(count demo_compass.observation)"
echo "== 6. Processes"
for s in $RESET_SERVICES; do
    printf '  %-28s %s\n' "$s" "$(systemctl is-active "$s" 2>/dev/null || true)"
done
