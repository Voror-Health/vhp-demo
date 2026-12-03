# Populate mode (POPULATE_SQL; README "Populate mode"): loads a Dev-Populate.sql-style file in place of the install's
# own config rows and seed, then builds what its config rows name: MySQL and RabbitMQ users with their passwords,
# the queues its queue readers read, and the folders its paths point at. Sourced by phase config.
# shellcheck shell=bash

[ -f "$POPULATE_SQL" ] || die "POPULATE_SQL: no file $POPULATE_SQL"
base="populate:$(basename "$POPULATE_SQL")"
key="$base:$( { sha256sum < "$POPULATE_SQL"; echo "${DEMO_HOST_MAP:-}" | sha256sum; } | sha256sum | cut -c1-16)"

# --- 1. Load the file (host names rewritten; its config rows are REPLACEd). The first load uses plain INSERTs, so
# any error shows; a changed file is loaded again with INSERT IGNORE: new rows are added, config rows replaced, and
# other rows already there are kept (to replace those, run Dev-Reset.sql first).
if [ "$(mysql_value "SELECT COUNT(*) FROM vhp_install.loaded WHERE item='$key'")" != 0 ]; then
    log "Already loaded: $(basename "$POPULATE_SQL") (this version)"
elif [ "$(mysql_value "SELECT COUNT(*) FROM vhp_install.loaded WHERE item LIKE '$base:%'")" != 0 ]; then
    log "Loading the changed $(basename "$POPULATE_SQL") again: config rows replaced, other rows only added"
    python3 "$HERE/lib/populate.py" render --again "$POPULATE_SQL" | mysql_root \
        || die "loading $POPULATE_SQL failed (the error above names the line)"
    mysql_root -e "INSERT INTO vhp_install.loaded (item) VALUES ('$key')"
else
    log "Loading $(basename "$POPULATE_SQL")"
    # Marked before loading: if the load stops part way, the next run loads it with INSERT IGNORE.
    mysql_root -e "INSERT IGNORE INTO vhp_install.loaded (item) VALUES ('$base:started')"
    python3 "$HERE/lib/populate.py" render "$POPULATE_SQL" | mysql_root \
        || die "loading $POPULATE_SQL failed (the error above names the line)"
    mysql_root -e "INSERT INTO vhp_install.loaded (item) VALUES ('$key')"
fi
# The reader refuses to start when instance.hostname isn't this machine's own host name, which need not be
# VHP_HOSTNAME (DEMO_HOST_MAP would write that). A NULL host name is filled in by the reader itself.
mysql_db sftpreader -e "UPDATE instance SET hostname = NULL"
left=$(mysql_value "SELECT CONCAT(app_id, '/', config_id) FROM config.config
                    WHERE config_data LIKE '%discoverydataservice.net%' OR config_data LIKE '%dev-demo3%'
                       OR config_data LIKE '%your-casdoor-host%'" | tr '\n' ' ')
[ -z "$left" ] || warn "config rows still naming another host (set DEMO_HOST_MAP): $left"

# --- 1b. This box's secrets in place of the file's (unless CASDOOR_EXPORT: then demo3's Casdoor and secrets as they
# are). One demo password for every password in the rows (DEMO_PASSWORD, or generated once into secrets.env), and
# each Casdoor application's client id and secret derived from this box's seed. Re-runs give the same values.
if [ -z "${CASDOOR_EXPORT:-}" ]; then
    ensure_secret PW_DEMO 24
    ensure_secret DEMO_CLIENT_SEED 48
    export DEMO_PASSWORD=${DEMO_PASSWORD:-$PW_DEMO}
    log "Replacing the file's passwords and Casdoor client secrets with this box's"
    mysql_root -N -B -e "SELECT app_id, config_id, config_data FROM config.config" \
        | python3 "$HERE/lib/populate.py" rotate | mysql_db config || die "replacing the secrets in the config rows failed"
    [ "$(mysql_value "SELECT COUNT(*) FROM config.config WHERE INSTR(config_data, '__VHP_') > 0")" = 0 ] \
        || die "some config rows still hold a __VHP_...__ placeholder after replacing the secrets"
fi

# --- 2. What the rows need (kept root-only: it holds their passwords). --------------------------------------------
PLAN=$VHP_ETC/populate-plan.json
( umask 077; mysql_root -N -B -e "SELECT app_id, config_id, config_data FROM config.config" \
    | python3 "$HERE/lib/populate.py" plan > "$PLAN" ) || die "could not read the config rows"
problems=$(jq -r '.problems[]' "$PLAN")
if [ -n "$problems" ]; then
    printf '  %s\n' "${problems//$'\n'/$'\n'  }" >&2
    die "the config rows in $(basename "$POPULATE_SQL") disagree with each other (above); fix the file and run --from config"
fi

# --- 3. MySQL users, at localhost and 127.0.0.1, with ALL on each database their rows name. ------------------------
log "MySQL users from the config rows"
jq -c '.mysql[]' "$PLAN" | while read -r m; do
    user=$(jq -r .user <<<"$m"); pw=$(jq -r .password <<<"$m")
    [[ $user =~ ^[A-Za-z0-9_.-]+$ ]] || die "MySQL user name '$user' has unexpected characters"
    for h in $(jq -r '.hosts[]' <<<"$m"); do
        case "$h" in localhost|127.0.0.1|"$VHP_HOSTNAME") ;; *) warn "MySQL user $user: rows point at host $h, not this one (DEMO_HOST_MAP)";; esac
    done
    {
        pwq=${pw//\\/\\\\}; pwq=${pwq//\'/\'\'}
        for h in localhost 127.0.0.1; do
            echo "CREATE USER IF NOT EXISTS '$user'@'$h' IDENTIFIED BY '$pwq';"
            echo "ALTER USER '$user'@'$h' IDENTIFIED BY '$pwq';"
        done
        # The EMIS code, location and user imports (publisher_common) and admin resource copies (ehr) use work tables in tmp.
        if jq -e '.databases | any(. == "publisher_common" or . == "ehr")' <<<"$m" >/dev/null; then
            echo "GRANT ALL PRIVILEGES ON tmp.* TO '$user'@'localhost', '$user'@'127.0.0.1';"
        fi
        for db in $(jq -r '.databases[]' <<<"$m"); do
            [[ $db =~ ^[A-Za-z0-9_]+$ ]] || continue
            echo "GRANT ALL PRIVILEGES ON \`$db\`.* TO '$user'@'localhost', '$user'@'127.0.0.1';"
        done
    } | mysql_root || die "creating MySQL user $user failed"
    printf '  %-12s %s\n' "$user" "$(jq -r '.databases | join(" ")' <<<"$m")"
done

# --- 4. RabbitMQ users, exchanges, and the queues the readers read (bound with the key after the last '-'). --------
log "RabbitMQ users and queues from the config rows"
jq -c '.rabbit[]' "$PLAN" | while read -r r; do
    user=$(jq -r .user <<<"$r")
    if rabbitmqctl list_users --silent | awk '{print $1}' | grep -qx "$user"; then
        jq -j .password <<<"$r" | rabbitmqctl change_password "$user" >/dev/null
    else
        jq -j .password <<<"$r" | rabbitmqctl add_user "$user" >/dev/null
    fi
    rabbitmqctl set_user_tags "$user" administrator >/dev/null
    rabbitmqctl set_permissions -p / "$user" '.*' '.*' '.*' >/dev/null
    nodes=$(jq -r .nodes <<<"$r")
    case "$nodes" in *:5671) ;; *:5672) jq -e .ssl <<<"$r" >/dev/null && warn "rabbit rows ask for TLS on 5672" ;;
                     *) warn "RabbitMQ user $user: nodes '$nodes' (this host listens on 5672, and 5671 with TLS)" ;; esac
    printf '  user %s (%s)\n' "$user" "$nodes"
done
rmq() { rabbitmqadmin -c /root/.rabbitmqadmin.conf "$@" >/dev/null; }
for x in $(jq -r '.exchanges[]' "$PLAN"); do
    rmq declare exchange name="$x" type=topic durable=true arguments="{\"alternate-exchange\":\"$x-DLE\"}"
    rmq declare exchange name="$x-DLE" type=fanout durable=true
    rmq declare queue name="$x-DLQ" durable=true
    rmq declare binding source="$x-DLE" destination="$x-DLQ"
done
jq -r '.queues[] | [.queue, .exchange, .routing_key] | @tsv' "$PLAN" | while IFS=$'\t' read -r q x k; do
    rmq declare queue name="$q" durable=true
    rmq declare binding source="$x" destination="$q" routing_key="$k"
    printf '  queue %s <- %s (key %s)\n' "$q" "$x" "$k"
done

# --- 5. Folders the rows and the SFTP Reader configurations point at. ------------------------------------------------
log "Folders"
make_dir() {   # make_dir <path> <why>
    case "$1" in /*) ;; *) return 0 ;; esac
    case "$1" in /|/etc*|/usr*|/bin*|/sbin*|/lib*|/boot*|/proc*|/sys*|/dev*) die "refusing to use $1 ($2)";; esac
    install -d -m 2775 -o tomcat -g vhp "$1"
    printf '  %-36s %s\n' "$1" "$2"
}
jq -r '.folders[] | [.path, .from] | @tsv' "$PLAN" | while IFS=$'\t' read -r p why; do make_dir "$p" "$why"; done
mysql_root -N -B -e "SELECT configuration_id, IFNULL(temp_directory, ''), IFNULL(shared_storage_path, '') FROM sftpreader.configuration" \
    | while IFS=$'\t' read -r c t s; do
        if [ -n "$t" ]; then make_dir "${t%/}" "sftpreader configuration $c temp_directory"; fi
        if [ -n "$s" ]; then make_dir "${s%/}" "sftpreader configuration $c shared_storage_path"; fi
    done
DROPS=$(mysql_root -N -B -e "SELECT remote_path FROM sftpreader.configuration_sftp WHERE hostname = ''" | sed 's:/*$::' | sort -u)
for d in $DROPS; do make_dir "$d" "SFTP Reader drop folder (remote_path)"; done
KILL_DIR=$(jq -r '.kill_dir // empty' "$PLAN")
if [ -n "$KILL_DIR" ]; then install -d -m 2775 -o vhp -g vhp "$KILL_DIR"; printf '  %-36s %s\n' "$KILL_DIR" "queue readers' kill/exit files"; fi

# --- 6. The optional EMIS organisation map (test-system.env), as in the install's own seed. ------------------------
if [ -n "${EMIS_ORG_GUID:-}" ]; then
    cfg=$(mysql_value "SELECT configuration_id FROM sftpreader.configuration WHERE software_content_type = 'EMISCSV' LIMIT 1")
    mysql_db sftpreader -e "INSERT INTO emis_organisation_map (guid, name, ods_code) VALUES ('$EMIS_ORG_GUID', '${cfg:-test-emis}', '$EMIS_ODS_CODE') ON DUPLICATE KEY UPDATE ods_code = VALUES(ods_code)"
fi

# --- 6b. Casdoor (without CASDOOR_EXPORT): the applications and users the rows name, with this box's secrets, and the
# roles in templates/casdoor-demo.json. Only what is missing is added, so a re-run keeps users and their ids.
if [ -z "${CASDOOR_EXPORT:-}" ]; then
    log "Casdoor: $(jq '.apps | length' "$PLAN") applications and $(jq '.casdoor_users | length' "$PLAN") users from the rows, roles from casdoor-demo.json"
    seed=$(mktemp); chmod 0600 "$seed"
    python3 "$HERE/lib/casdoor_from_rows.py" "$PLAN" "${CASDOOR_DEMO_FILE:-$HERE/templates/casdoor-demo.json}" > "$seed" \
        || die "could not build Casdoor's seed from the config rows"
    casdoor_seed "$seed"; rm -f "$seed"
    t=$(jq -c '.tokens[] | select(.app_id == "queuereader" and .row == "datasteward")' "$PLAN")
    if [ -n "$t" ]; then
        casdoor_check "$(jq -r .client_id <<<"$t")" "$(jq -r .client_secret <<<"$t")" \
                      "$(jq -r .user <<<"$t")" "$(jq -r .password <<<"$t")"
    fi
fi

# --- 7. Layout for apps, verify and the reset tools. -----------------------------------------------------------------
readers=$(jq -r '[.readers[].config_id] | join(" ")' "$PLAN")
queues=$(jq -r '[.queues[].queue] + [.exchanges[] | . + "-DLQ"] | join(" ")' "$PLAN")
instances=$(mysql_value "SELECT GROUP_CONCAT(instance_name ORDER BY instance_name SEPARATOR ' ') FROM sftpreader.instance")
reset_dirs=$( { jq -r '.folders[].path' "$PLAN"
                mysql_root -N -B -e "SELECT temp_directory FROM sftpreader.configuration WHERE temp_directory IS NOT NULL
                                     UNION SELECT shared_storage_path FROM sftpreader.configuration WHERE shared_storage_path IS NOT NULL"; } \
              | sed 's:/*$::' | grep '^/' | sort -u | tr '\n' ' ')
write_layout "$readers" "$instances" "$(jq -r .im_context "$PLAN")" "${reset_dirs% }" "$(echo $DROPS)" "$queues" "${KILL_DIR:-$QUEUEREADER_HOME/kill}"
log "Populate mode: readers $readers; SFTP Reader instances $instances; IM at /$(jq -r .im_context "$PLAN")"
