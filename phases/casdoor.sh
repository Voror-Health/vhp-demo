# Casdoor from its native Linux release, on 127.0.0.1:8000 behind nginx (https://$VHP_HOSTNAME:8443), storing its
# data in the MySQL database casdoor. Seeded once from init_data.json: the install's own (lib/casdoor_init.py), or
# demo3's when CASDOOR_EXPORT is set (lib/casdoor_from_export.py; README "Casdoor from demo3").
# shellcheck shell=bash

CASDOOR_DIR=$VHP_OPT/casdoor/$CASDOOR_VERSION
if [ ! -x "$CASDOOR_DIR/casdoor" ]; then
    log "Downloading Casdoor $CASDOOR_VERSION"
    tmp=$(mktemp -d)
    curl -fsSL "https://github.com/casdoor/casdoor/releases/download/$CASDOOR_VERSION/casdoor_Linux_x86_64.tar.gz" -o "$tmp/casdoor.tgz"
    echo "$CASDOOR_SHA256  $tmp/casdoor.tgz" | sha256sum -c --quiet - || die "Casdoor download checksum mismatch"
    install -d "$CASDOOR_DIR"
    tar -xzf "$tmp/casdoor.tgz" -C "$CASDOOR_DIR"
    rm -rf "$tmp"
    [ -x "$CASDOOR_DIR/casdoor" ] || die "no casdoor binary in the $CASDOOR_VERSION archive"
fi
ln -sfn "$CASDOOR_DIR" "$VHP_OPT/casdoor/current"
install -d "$CASDOOR_DIR/logs"
chown -R casdoor:casdoor "$CASDOOR_DIR"   # Casdoor writes logs/ and its local files; app.conf is made root-owned below

# initDataNewOnly = true: init_data.json only ever adds missing objects. Without it Casdoor deletes and re-creates
# every listed user on each start, with a new id, and DataSteward's User Manager is keyed by that id.
umask 027
cat > "$CASDOOR_DIR/conf/app.conf" <<EOF
appname = casdoor
httpaddr = 127.0.0.1
httpport = 8000
runmode = prod
copyrequestbody = true
driverName = mysql
dataSourceName = casdoor:$PW_MYSQL_CASDOOR@tcp(127.0.0.1:3306)/
dbName = casdoor
tableNamePrefix =
showSql = false
redisEndpoint =
defaultStorageProvider =
isCloudIntranet = false
authState = "casdoor"
socks5Proxy =
verificationCodeTimeout = 10
initScore = 0
logPostOnly = true
isUsernameLowered = false
origin = $CASDOOR_URL
originFrontend =
staticBaseUrl = "https://cdn.casbin.org"
isDemoMode = false
batchSize = 100
enableErrorMask = false
enableGzip = true
quota = {"organization": -1, "user": -1, "application": -1, "provider": -1}
logConfig = {"adapter":"file", "filename": "logs/casdoor.log", "maxdays":30, "perm":"0640"}
initAdminPassword = $PW_CASDOOR_ADMIN
initDataNewOnly = true
initDataFile = "./init_data.json"
EOF
umask 022
chown root:casdoor "$CASDOOR_DIR/conf/app.conf"; chmod 0640 "$CASDOOR_DIR/conf/app.conf"
install -m 0644 "$HERE/templates/casdoor.service" /etc/systemd/system/casdoor.service
systemctl daemon-reload
systemctl enable casdoor >/dev/null 2>&1

# The seed: written root-only, handed to Casdoor for one start-up, then removed (casdoor_seed in lib/common.sh).
seed=$(mktemp); chmod 0600 "$seed"
if [ -n "${POPULATE_SQL:-}" ] && [ -n "${CASDOOR_EXPORT:-}" ]; then
    # Populate mode, demo3's Casdoor as it is (tools/casdoor-export.sh): its applications, secrets, users and roles.
    [ -f "$CASDOOR_EXPORT" ] || die "CASDOOR_EXPORT: no file $CASDOOR_EXPORT"
    require_vars CASDOOR_USER_PASSWORD
    log "Casdoor seed from $CASDOOR_EXPORT"
    python3 "$HERE/lib/casdoor_from_export.py" "$CASDOOR_EXPORT" > "$seed" \
        || die "could not turn $CASDOOR_EXPORT into init_data.json"
elif [ -n "${POPULATE_SQL:-}" ]; then
    # Populate mode with this box's own secrets: the organisation now, the rest in phase config (phases/populate.sh).
    CASDOOR_ORG_ONLY=1 python3 "$HERE/lib/casdoor_init.py" > "$seed"
else
    python3 "$HERE/lib/casdoor_init.py" > "$seed"
fi
casdoor_seed "$seed"; rm -f "$seed"

if [ -n "${POPULATE_SQL:-}" ] && [ -n "${CASDOOR_EXPORT:-}" ]; then
    # Casdoor gives every user it imports a new id (it ignores the id in init_data.json; seen with v4.26.0), but
    # DataSteward's User Manager rows and the tokens' "sub" use demo3's. Put the exported ids back.
    n=0
    while IFS=$'\t' read -r owner name uid; do
        [[ $owner =~ ^[A-Za-z0-9_.-]+$ && $name =~ ^[A-Za-z0-9_.@-]+$ && $uid =~ ^[A-Za-z0-9-]+$ ]] \
            || { warn "user $owner/$name: id '$uid' left as Casdoor made it (unexpected characters)"; continue; }
        mysql_db casdoor -e "UPDATE user SET id = '$uid' WHERE owner = '$owner' AND name = '$name' AND id <> '$uid'"
        n=$((n + 1))
    done < <(jq -r '.users[] | select(.id != null and .id != "") | [.owner, .name, .id] | @tsv' "$CASDOOR_EXPORT")
    log "Casdoor: $n user ids set to demo3's"
    # One service user through one exported application (as the queue reader's datasteward row does).
    check_app=${CASDOOR_CHECK_APP:-queuereader}
    id=$(jq -r --arg a "$check_app" '.applications[] | select(.name == $a) | .clientId' "$CASDOOR_EXPORT")
    secret=$(jq -r --arg a "$check_app" '.applications[] | select(.name == $a) | .clientSecret' "$CASDOOR_EXPORT")
    [ -n "$id" ] || die "the export has no application $check_app (set CASDOOR_CHECK_APP)"
    casdoor_check "$id" "$secret" "${CASDOOR_CHECK_USER:-svc-queuereader}" "$CASDOOR_USER_PASSWORD"
    unset id secret
elif [ -n "${POPULATE_SQL:-}" ]; then
    log "Casdoor ready at $CASDOOR_URL: organisation only; applications, users and roles follow in phase config"
else
    casdoor_check "$CASDOOR_CLIENT_ID" "$PW_CASDOOR_CLIENT_SECRET" svc-queuereader "$PW_SVC_QUEUEREADER"
    log "Casdoor ready at $CASDOOR_URL"
fi
