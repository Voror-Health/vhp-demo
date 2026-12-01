# Baseline snapshot and restore of the demo databases, used by tools/baseline.sh, tools/reset-pipeline.sh and the
# install's baseline phase. Sourced after lib/common.sh.
#
# A baseline is one dump file per table plus a manifest of each table's fingerprint (CHECKSUM TABLE and
# AUTO_INCREMENT). A reset compares every table with the manifest and reloads only the ones that differ, drops tables
# that did not exist at baseline time, and recreates tables that have gone. That covers whatever a run writes,
# including tables no list names (Dev-Reset.sql truncated about 60 tables; the pipeline code writes 170 or so).
# shellcheck shell=bash

BASELINE_DIR=${BASELINE_DIR:-$VHP_VAR/baseline}

# What phase config set up on this box (queue readers, queues, folders); an --env file's settings still win.
if [ -f "$LAYOUT_FILE" ]; then . "$LAYOUT_FILE"; fi

# Databases a run writes to: restored by every reset. reference and information_model are included because the
# transforms can write to them (IMClient creates concept ids); checking them costs a full read of each table.
RESET_DATABASES=${RESET_DATABASES:-"sftpreader admin audit eds ehr publisher_transform publisher_common subscriber_transform_demo_compass demo_compass reference information_model"}
# Tables the apps write while idle (the SFTP Reader's polling log, the apps' heartbeats): left out of the comparison,
# so a dry run lists only what a run changed, and never restored. As db.table.
RESET_IGNORE_TABLES=${RESET_IGNORE_TABLES:-"sftpreader.configuration_polling_attempt audit.application_heartbeat"}
# Restored only with --include-config: settings people change on purpose (config rows, DataSteward screens).
CONFIG_DATABASES=${CONFIG_DATABASES:-"config datasteward"}
# Folders emptied by a reset (their contents, not the folders). The drop folder only with --clear-drop.
RESET_DIRS=${RESET_DIRS:-"$VHP_VAR/shared $VHP_VAR/sftpreader/tmp"}
DROP_DIRS=${DROP_DIRS:-"$VHP_VAR/drop"}
# What writes to the databases: stopped for a snapshot or a reset, started again afterwards (in this order).
RESET_SERVICES=${RESET_SERVICES:-"tomcat vhp-queuereader@inbound vhp-queuereader@protocol vhp-queuereader@transform vhp-queuereader@subscriber"}
RESET_QUEUES=${RESET_QUEUES:-"VhpInbound-All VhpInbound-DLQ VhpProtocol-All VhpProtocol-DLQ VhpTransform-All VhpTransform-DLQ VhpSubscriber-All VhpSubscriber-DLQ"}
RABBITMQADMIN_CONF=${RABBITMQADMIN_CONF:-/root/.rabbitmqadmin.conf}
QUEUEREADER_DIR=${QUEUEREADER_DIR:-$QUEUEREADER_HOME/kill}

# Prints "db<TAB>table<TAB>checksum<TAB>auto_increment" for every base table of one database, sorted.
fingerprint_db() {
    local db=$1 tables list
    tables=$(mysql_root -N -B -e "SELECT table_name FROM information_schema.tables
                                  WHERE table_schema='$db' AND table_type='BASE TABLE' ORDER BY table_name")
    [ -n "$tables" ] || return 0
    list=$(sed "s/.*/\`$db\`.\`&\`/" <<<"$tables" | paste -sd, -)
    # information_schema caches AUTO_INCREMENT for a day by default; 0 reads the live value. An empty table that
    # hasn't been opened since MySQL started reports NULL, and 1 once something opens it: both mean "next id 1".
    LC_ALL=C join -t $'\t' \
        <(mysql_root -N -B -e "CHECKSUM TABLE $list" | awk -F'\t' '{split($1, p, "."); print p[2] "\t" $2}' | LC_ALL=C sort) \
        <(mysql_root -N -B -e "SET SESSION information_schema_stats_expiry = 0;
                               SELECT table_name, IFNULL(auto_increment, 1) FROM information_schema.tables
                               WHERE table_schema='$db' AND table_type='BASE TABLE'" | LC_ALL=C sort) \
        | awk -v db="$db" -F'\t' '{print db "\t" $1 "\t" $2 "\t" $3}'
}

stop_writers() {
    local s
    for s in $(tr ' ' '\n' <<<"$RESET_SERVICES" | tac); do systemctl stop "$s" 2>/dev/null || true; done
}
start_writers() {
    local s
    for s in $RESET_SERVICES; do
        systemctl start "$s" || warn "could not start $s"
        if [ "$s" = tomcat ]; then sleep 20; fi   # the queue readers call the webapps as they start
    done
    return 0
}

# take_baseline <db...>: dumps every table of each database and writes the manifest. Writers must be stopped.
take_baseline() {
    local db t tmp=$BASELINE_DIR.new
    rm -rf "$tmp"; mkdir -p "$tmp"; chmod 0700 "$tmp"   # the dumps hold every row, config secrets included
    : > "$tmp/manifest.tsv"
    for db in "$@"; do
        [ "$(mysql_value "SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name='$db'")" = 1 ] \
            || { warn "database $db does not exist; left out of the baseline"; continue; }
        log "  $db"
        install -d "$tmp/$db"
        fingerprint_db "$db" >> "$tmp/manifest.tsv"
        for t in $(awk -F'\t' -v db="$db" '$1 == db {print $2}' "$tmp/manifest.tsv"); do
            mysqldump_root --single-transaction --skip-dump-date --no-tablespaces --triggers --hex-blob "$db" "$t" \
                | zstd -q -T0 -o "$tmp/$db/$t.sql.zst" || die "dumping $db.$t failed"
        done
    done
    date -Is > "$tmp/taken_at"
    rm -rf "$BASELINE_DIR"; mv "$tmp" "$BASELINE_DIR"
    log "Baseline: $(wc -l < "$BASELINE_DIR/manifest.tsv") tables, $(du -sh "$BASELINE_DIR" | cut -f1) in $BASELINE_DIR"
}

# diff_baseline <db...>: prints "<action><TAB>db<TAB>table" for each table that differs from the baseline:
# restore (changed), drop (new since the baseline), create (gone since the baseline).
diff_baseline() {
    local db
    [ -f "$BASELINE_DIR/manifest.tsv" ] || die "no baseline in $BASELINE_DIR (run tools/baseline.sh on a clean system first)"
    for db in "$@"; do
        grep -q "^$db"$'\t' "$BASELINE_DIR/manifest.tsv" || { warn "$db is not in the baseline; skipped"; continue; }
        LC_ALL=C join -t $'\t' -a1 -a2 -e MISSING -o 0,1.2,1.3,2.2,2.3 \
            <(awk -F'\t' -v db="$db" '$1 == db {print $2 "\t" $3 "\t" $4}' "$BASELINE_DIR/manifest.tsv" | LC_ALL=C sort) \
            <(fingerprint_db "$db" | cut -f2- | LC_ALL=C sort) \
        | awk -F'\t' -v db="$db" -v ignore=" $RESET_IGNORE_TABLES " '
            index(ignore, " " db "." $1 " ") { next }
            $3 == "0" { $3 = "1" }   # baselines taken before 2026-12-01 wrote an unopened table as 0
            $2 == "MISSING" { print "drop\t"    db "\t" $1; next }
            $4 == "MISSING" { print "create\t"  db "\t" $1; next }
            $2 != $4 || $3 != $5 { print "restore\t" db "\t" $1 }'
    done
}

# restore_tables: reads diff_baseline output on stdin and applies it.
restore_tables() {
    local action db t n=0
    while IFS=$'\t' read -r action db t; do
        case "$action" in
            drop)    mysql_root -e "SET FOREIGN_KEY_CHECKS=0; DROP TABLE \`$db\`.\`$t\`" ;;
            restore|create)
                # The dump has DROP TABLE IF EXISTS, CREATE TABLE (with AUTO_INCREMENT), the rows and the triggers.
                zstd -dc "$BASELINE_DIR/$db/$t.sql.zst" | mysql_db "$db" || die "restoring $db.$t failed" ;;
        esac
        printf '  %-8s %s.%s\n' "$action" "$db" "$t"
        n=$((n + 1))
    done
    log "$n table(s) put back"
}
