# Writes every config row (lib/config_rows.py). Re-running rewrites them from test-system.env and secrets.env.
# Rows added by hand under other config_ids are left alone. In populate mode (POPULATE_SQL) the rows come from that
# file instead (phases/populate.sh). Either way it writes /etc/vhp/layout.env for the later phases and the tools.
# shellcheck shell=bash

if [ -n "${POPULATE_SQL:-}" ]; then
    . "$HERE/phases/populate.sh"
else
    python3 "$HERE/lib/config_rows.py" | mysql_db config || die "writing the config rows failed"
    write_layout "inbound protocol transform subscriber" "$EMIS_ODS_CODE" "vhp-information-model" \
        "$VHP_VAR/shared $VHP_VAR/sftpreader/tmp" "$VHP_VAR/drop" \
        "VhpInbound-All VhpInbound-DLQ VhpProtocol-All VhpProtocol-DLQ VhpTransform-All VhpTransform-DLQ VhpSubscriber-All VhpSubscriber-DLQ" \
        "$QUEUEREADER_HOME/kill"
fi
log "Config rows:"
mysql_root -N -B -e "SELECT app_id, GROUP_CONCAT(config_id ORDER BY config_id SEPARATOR ', ') FROM config.config GROUP BY app_id" \
    | while IFS=$'\t' read -r app ids; do printf '  %-18s %s\n' "$app" "$ids"; done
