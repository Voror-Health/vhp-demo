# Checks the installed system end to end, short of processing a file (SAMPLE-RUN.md does that). Prints PASS/FAIL per
# check. Tokens and passwords only ever travel in curl config read from a pipe or on stdin, never on a command line
# (other users can read those), and are never printed. Run on its own with: ./install.sh --only verify
# shellcheck shell=bash

load_layout
ODS=$EMIS_ODS_CODE
fails=0
check() {   # check "<description>" <command...>
    local what=$1; shift
    if "$@" >/dev/null 2>&1; then printf '  \033[32mPASS\033[0m %s\n' "$what"
    else printf '  \033[31mFAIL\033[0m %s\n' "$what"; fails=$((fails + 1)); fi
}
http_code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
code_is() { local want=$1; shift; [[ " $want " == *" $(http_code "$@") "* ]]; }
# curl with a bearer token, passed in a config file on a pipe
authed() { local t=$1; shift; curl -s -K <(printf 'header = "Authorization: Bearer %s"\n' "$t") "$@"; }
has_roles() { local t=$1 r; shift; [ -n "$t" ] || return 1
    for r in "$@"; do jwt_payload "$t" | jq -e --arg r "$r" '[.roles[]?.name] | index($r) != null' || return 1; done; }

log "Services"
for s in mysql rabbitmq-server casdoor tomcat nginx; do check "$s is running" systemctl is-active --quiet "$s"; done
for q in $QUEUE_READERS; do check "vhp-queuereader@$q is running" systemctl is-active --quiet "vhp-queuereader@$q"; done

log "TLS and Casdoor"
check "$APP_URL is served with a certificate this host trusts" curl -fsS -o /dev/null "$APP_URL/vhp-test-ca.crt"
check "Casdoor answers at $CASDOOR_URL" curl -fsS -o /dev/null "$CASDOOR_URL/"
casdoor_admin_login() {
    jq -n --arg p "$PW_CASDOOR_ADMIN" '{application:"app-built-in", organization:"built-in", username:"admin", password:$p, type:"login"}' \
        | curl -s -X POST "$CASDOOR_URL/api/login" -H 'Content-Type: application/json' --data @- | jq -e '.status == "ok"'
}
check "Casdoor built-in/admin signs in with PW_CASDOOR_ADMIN" casdoor_admin_login

if [ -n "${POPULATE_SQL:-}" ]; then
    # Every service user the rows name, through the application of the same app_id's auth row (as the apps do).
    PLAN=$VHP_ETC/populate-plan.json
    [ -f "$PLAN" ] || die "no $PLAN (phase config writes it)"
    token_for() {   # token_for <app_id> <row>: prints the token
        local t; t=$(jq -c --arg a "$1" --arg r "$2" '.tokens[] | select(.app_id == $a and .row == $r)' "$PLAN")
        [ -n "$t" ] || return 0
        CASDOOR_CLIENT_ID=$(jq -r .client_id <<<"$t") PW_CASDOOR_CLIENT_SECRET=$(jq -r .client_secret <<<"$t") \
            service_token "$(jq -r .user <<<"$t")" "$(jq -r .password <<<"$t")"
    }
    while IFS=$'\t' read -r app row user casapp; do
        tok=$(token_for "$app" "$row")
        check "$app/$row: $user gets a token through Casdoor application $casapp" test -n "$tok"
        if [ "$row" = datasteward ]; then
            check "  ... with role vhp_service (DataSteward's machine API needs it)" has_roles "$tok" vhp_service
        fi
    done < <(jq -r '.tokens[] | [.app_id, .row, .user, .app] | @tsv' "$PLAN")
    T_QR=$(token_for queuereader datasteward)
    T_SFTP=$(token_for sftpreader datasteward)
    SUBSCRIBERS=$(jq -r '.subscribers | join(" ")' "$PLAN")
else
    T_SFTP=$(service_token svc-sftpreader "$PW_SVC_SFTPREADER")
    T_MSG=$(service_token svc-messaging-api "$PW_SVC_MESSAGING_API")
    T_QR=$(service_token svc-queuereader "$PW_SVC_QUEUEREADER")
    T_DDS=$(service_token svc-dds-ui "$PW_SVC_DDS_UI")
    T_ADMIN=$(service_token "$ADMIN_USER" "$PW_ADMIN_USER")
    check "svc-sftpreader token has vhp_service, vhp_messaging_post" has_roles "$T_SFTP" vhp_service vhp_messaging_post
    check "svc-queuereader token has vhp_service, vhp_im_client"     has_roles "$T_QR" vhp_service vhp_im_client
    check "svc-messaging-api token has vhp_service"                  has_roles "$T_MSG" vhp_service
    check "svc-dds-ui token has vhp_service"                         has_roles "$T_DDS" vhp_service
    check "$ADMIN_USER token has vhp_ui_admin, vhp_ui_user"          has_roles "$T_ADMIN" vhp_ui_admin vhp_ui_user
    SUBSCRIBERS=demo_compass
fi

log "Webapps"
dpa_true()        { [ "$(authed "$T_QR" "$APP_URL/vhp-datasteward/machine-api/organisation/hasDPA?organisationId=$ODS")" = true ]; }
distribution_ok() { authed "$T_QR" "$APP_URL/vhp-datasteward/machine-api/organisation/distributionProjects?odsCode=$ODS" \
                        | jq -e --arg s "$1" 'map(.configName) | index($s) != null'; }
post_retired()    { [ "$(authed "$T_SFTP" -o /dev/null -w '%{http_code}' -X POST "$APP_URL/vhp-api/api/PostMessage")" = 410 ]; }
# The status API answers even when the reader failed to start (state FAILED), so check the state too.
sftp_status()     { authed "$T_SFTP" "$APP_URL/vhp-sftpreader/$1/api/status" | jq -e '.state == "RUNNING"'; }
im_client_ok()    { local c; c=$(authed "$T_QR" -o /dev/null -w '%{http_code}' "$APP_URL/$IM_CONTEXT/client/Concept/Id?scheme=SNOMED&code=0")
                    [ "$c" != 401 ] && [ "$c" != 403 ] && [ "$c" != 000 ]; }
no_dpa_override_error() { ! grep -q 'OrganisationCache.*from a jar' "$TOMCAT_HOME/logs/catalina.out"; }
check "DataSteward health"                                         curl -fsS -o /dev/null "$APP_URL/vhp-datasteward/public/system/health"
check "DataSteward /public/organisation is 404 (public surface closed)" code_is 404 "$APP_URL/vhp-datasteward/public/organisation?searchData="
check "DataSteward hasDPA($ODS) is true for the queue reader's user" dpa_true
for s in $SUBSCRIBERS; do
    check "DataSteward distributionProjects($ODS) names $s"        distribution_ok "$s"
done
check "vhp-api refuses PostMessageAsync without a token (401)"     code_is 401 -X POST "$APP_URL/vhp-api/api/PostMessageAsync"
check "vhp-api answers 410 to the SFTP Reader's user on retired PostMessage (valve + roles work)" post_retired
for inst in $SFTP_INSTANCES; do
    check "SFTP Reader instance $inst is running (status API)"    sftp_status "$inst"
done
check "IM /$IM_CONTEXT/client/* lets the queue reader's user in (not 401/403)" im_client_ok
check "DDS UI serves its Casdoor login config"                     curl -fsS -o /dev/null "$APP_URL/vhp-dds-ui/public/system/auth-config"
check "no 'OrganisationCache loaded from a jar' error in the Tomcat log" no_dpa_override_error

log "Demo panel"
demo_credentials
# BASIC credentials go to curl in a config file on a pipe, like the tokens.
basic() { local u=$1 p=$2; shift 2; curl -s -K <(printf 'user = "%s:%s"\n' "$u" "$p") "$@"; }
panel_ok()   { basic "$DEMO_USER" "$DEMO_PASSWORD" "$APP_URL/index.html" | grep -q 'Data Steward'; }
landing_ok() { curl -s "$APP_URL/" | grep -q "Demo Username: $DEMO_USER"; }
rabbit_ui()  { basic "$DEMO_USER" "$DEMO_PASSWORD" "$APP_URL/rabbitmq/api/whoami" | jq -e --arg u "$DEMO_USER" '.name == $u'; }
check "the panel at /index.html asks for a login (401)"               code_is 401 "$APP_URL/index.html"
check "the panel opens for $DEMO_USER with the demo password"         panel_ok
check "the front page at / is open and shows $DEMO_USER"               landing_ok
check "RabbitMQ management answers on $APP_URL/rabbitmq/ for $DEMO_USER" rabbit_ui
if [ -n "${POPULATE_SQL:-}" ] && [ -z "${CASDOOR_EXPORT:-}" ]; then
    demo_signin() {
        local a; a=$(jq -c '.apps[] | select(.name == "vhp-dds-ui")' "$VHP_ETC/populate-plan.json")
        [ -n "$a" ] && test -n "$(CASDOOR_CLIENT_ID=$(jq -r .client_id <<<"$a") PW_CASDOOR_CLIENT_SECRET=$(jq -r .client_secret <<<"$a") \
                                  service_token "$DEMO_USER" "$DEMO_PASSWORD")"
    }
    check "$DEMO_USER signs in to Casdoor (DDS UI application) with the same password" demo_signin
    admin_signin() {
        local a; a=$(jq -c '.apps[] | select(.name == "vhp-dds-ui")' "$VHP_ETC/populate-plan.json")
        has_roles "$(CASDOOR_CLIENT_ID=$(jq -r .client_id <<<"$a") PW_CASDOOR_CLIENT_SECRET=$(jq -r .client_secret <<<"$a") \
                     service_token "$ADMIN_USER" "$PW_ADMIN_USER")" vhp_ui_admin
    }
    check "$ADMIN_USER signs in to Casdoor with PW_ADMIN_USER and has vhp_ui_admin" admin_signin
fi

log "RabbitMQ"
has_consumer() { rabbitmqadmin -c /root/.rabbitmqadmin.conf -f raw_json list queues name consumers \
                     | jq -e --arg q "$1" '.[] | select(.name == $q) | .consumers >= 1'; }
for q in $RESET_QUEUES; do
    case "$q" in *-DLQ) continue ;; esac
    check "$q has a consumer" has_consumer "$q"
done

if [ "$fails" -gt 0 ]; then
    warn "$fails check(s) failed. Logs: $TOMCAT_HOME/logs/catalina.out, journalctl -u casdoor, journalctl -u vhp-queuereader@<config id>"
else
    log "All checks passed"
fi
first_inst=${SFTP_INSTANCES%% *}
cat <<EOF

  Panel:     $APP_URL/  (shows the demo login; the panel is $APP_URL/index.html)
  Apps:      $APP_URL/vhp-dds-ui/   $APP_URL/vhp-datasteward/   $APP_URL/vhp-sftpreader/$first_inst/
  RabbitMQ:  $APP_URL/rabbitmq/  (user $DEMO_USER)
  Casdoor:   $CASDOOR_URL/  (built-in/admin, password PW_CASDOOR_ADMIN)
EOF
if [ -n "${POPULATE_SQL:-}" ] && [ -n "${CASDOOR_EXPORT:-}" ]; then
    echo "  Users:     those of $(basename "$CASDOOR_EXPORT") (organisation voror), password CASDOOR_USER_PASSWORD"
elif [ -n "${POPULATE_SQL:-}" ]; then
    echo "  Users:     $(jq -r '.casdoor_users | join(", ")' "$VHP_ETC/populate-plan.json"), (organisation voror)"
    echo "             password: DEMO_PASSWORD, or PW_DEMO in $SECRETS_FILE; it is also every password in the config rows"
    echo "  Admin:     ${ADMIN_USER:-vhp-admin} (organisation voror), password PW_ADMIN_USER"
else
    echo "  Admin:     $ADMIN_USER (organisation voror), password PW_ADMIN_USER"
fi
cat <<EOF
  Passwords: $SECRETS_FILE (root only)
  Test CA:   $APP_URL/vhp-test-ca.crt  (install it in your browser or OS to trust the site)
  Drop dir:  $DROP_DIRS
EOF
