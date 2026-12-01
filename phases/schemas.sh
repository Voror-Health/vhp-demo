# Database schemas and reference data: the supplied files (README "Data files") plus the scripts in the releases.
# Each file is loaded once (vhp_install.loaded); to load a newer copy, drop the database (or delete its row in
# vhp_install.loaded) and run this phase again.
# shellcheck shell=bash

rel_db() { echo "$DOWNLOADS/$(release_repo "$1" | tr '/' '_')/$(release_tag "$1")/db"; }

missing=()
for entry in "${DATA_FILES[@]}"; do
    IFS='|' read -r base db required <<<"$entry"
    [ -n "${POPULATE_SQL:-}" ] && [ "$base" = sftpreader-interface-types ] && continue
    data_file "$base" >/dev/null || missing+=("$base")
done
[ ${#missing[@]} -eq 0 ] || die "missing data files in $VHP_DATA_DIR: ${missing[*]}"

# DataSteward: base schema, then the migrations in date order. The optional *_seed.sql (UM access profiles) is
# left out: DataSteward's admin screens only need the Casdoor role vhp_ui_admin.
log "datasteward"
load_sql_once datasteward "$(data_file datasteward)"
ds=$(rel_db "$REL_DATASTEWARD")
# Name order is not enough: _authorised_by_username widens a column that _project_distribution (same day) adds.
# Known migrations run in this order; any newer ones follow in name order.
DS_MIGRATIONS=(2026-11-17_project_distribution.sql 2026-11-17_project_authorised_by_username.sql
               2026-11-18_audit.sql 2026-11-18_user_manager.sql 2026-11-25_um_applications_delegations.sql)
for name in "${DS_MIGRATIONS[@]}"; do
    f=$(find "$ds" -path "*migrations/$name" | head -1)
    [ -n "$f" ] || die "the DataSteward release has no migrations/$name"
    load_sql_once datasteward "$f"
done
for f in $(find "$ds" -path '*migrations/*.sql' ! -name '*_seed.sql' | sort); do
    [[ " ${DS_MIGRATIONS[*]} " == *" $(basename "$f") "* ]] && continue
    warn "DataSteward migration $(basename "$f") is not in DS_MIGRATIONS; loading it in name order"
    load_sql_once datasteward "$f"
done

# SFTP Reader: schema.sql already has the 2026-11-25 storage columns, so its migration is not needed on a new DB.
log "sftpreader"
load_sql_once sftpreader "$(find "$(rel_db "$REL_SFTPREADER")" -path '*sftpreader-database/src/main/mysql/schema.sql' | head -1)"
if [ -z "${POPULATE_SQL:-}" ]; then   # in populate mode the populate file inserts them (phase config)
    load_sql_once sftpreader "$(data_file sftpreader-interface-types)"
fi

# Endeavour core, Compass and reference.
for entry in "${DATA_FILES[@]}"; do
    IFS='|' read -r base db required <<<"$entry"
    case "$base" in datasteward|sftpreader-interface-types) continue ;; esac
    log "$db"
    load_sql_once "$db" "$(data_file "$base")"
done

# DDS UI: the message formats row in the config DB (inserts it only if missing).
log "config (DDS UI message formats)"
mf=$(find "$(rel_db "$REL_DDS_UI")" -name '*_message_formats.sql' | head -1)
[ -n "$mf" ] && load_sql_once config "$mf" || warn "no message_formats script in the DDS UI release; it uses its built-in list"

log "Schema check:"
for db in datasteward sftpreader admin audit eds ehr publisher_transform publisher_common \
          subscriber_transform_demo_compass demo_compass reference information_model; do
    n=$(mysql_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$db'")
    printf '  %-36s %4s tables\n' "$db" "$n"
    [ "$n" -gt 0 ] || warn "database $db has no tables"
done
