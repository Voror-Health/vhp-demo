# Deploys the releases: the Casdoor valve into Tomcat's lib, the webapps (one SFTP Reader context per instance),
# and one queue reader per queue reader config row. Which ones: /etc/vhp/layout.env (phase config).
# shellcheck shell=bash

load_layout
systemctl stop tomcat 2>/dev/null || true
# Contexts left by an earlier run under other names (populate mode deploys the IM as its rows name it).
for old in "$TOMCAT_HOME"/webapps/vhp-information-model.war "$TOMCAT_HOME"/webapps/information-model.war; do
    [ "$(basename "$old" .war)" = "$IM_CONTEXT" ] || rm -rf "$old" "${old%.war}"
done

# --- Casdoor valve (every webapp's META-INF/context.xml names it) ---------------------------------------------------
valve_zip=$(release_file "$REL_LIBRARIES" casdoor-tomcat-valve-tomcat-lib.zip)
unzip -o -q "$valve_zip" -d "$TOMCAT_HOME/lib/"
ls "$TOMCAT_HOME"/lib/casdoor-tomcat-valve-*.jar >/dev/null 2>&1 || die "no casdoor-tomcat-valve jar in $valve_zip"
# The valve bundle must not bring its own servlet API or Tomcat classes.
dupes=$(ls "$TOMCAT_HOME/lib" | grep -E '^(jakarta\.servlet-api|tomcat-embed|servlet-api-)' || true)
[ -z "$dupes" ] || die "the valve bundle contains jars that clash with Tomcat: $dupes"

# --- webapps ----------------------------------------------------------------------------------------------------------
check_war() {
    local bad
    bad=$(unzip -l "$1" | awk '{print $4}' | grep -E 'WEB-INF/lib/(servlet-api|javax\.servlet-api|jersey-[a-z-]*-2\.|hk2-[a-z-]*-2\.|keycloak-[a-z-]*adapter)' || true)
    [ -z "$bad" ] || die "$(basename "$1") carries jars that break on Tomcat 11: $bad"
}
deploy_war() {   # deploy_war <file> <context file name without .war>
    check_war "$1"
    rm -rf "$TOMCAT_HOME/webapps/$2" "$TOMCAT_HOME/work/Catalina/localhost/$2"
    install -m 0640 -o tomcat -g vhp "$1" "$TOMCAT_HOME/webapps/$2.war"
    log "  $2.war  <- $(basename "$1")"
}
deploy_war "$(release_file "$REL_DATASTEWARD" vhp-datasteward.war)"             vhp-datasteward
deploy_war "$(release_file "$REL_MESSAGING_API" vhp-api.war)"                   vhp-api
deploy_war "$(release_file "$REL_DDS_UI" vhp-dds-ui.war)"                       vhp-dds-ui
deploy_war "$(release_file "$REL_INFORMATION_MODEL" vhp-information-model.war)" "$IM_CONTEXT"
# One SFTP Reader deployment per instance; the context file names the instance.
for inst in $SFTP_INSTANCES; do
    deploy_war "$(release_file "$REL_SFTPREADER" vhp-sftpreader.war)" "vhp-sftpreader#$inst"
    cat > "$TOMCAT_HOME/conf/Catalina/localhost/vhp-sftpreader#$inst.xml" <<EOF
<Context>
    <Parameter name="instance_name" value="$inst" override="false"/>
</Context>
EOF
done
chown -R tomcat:vhp "$TOMCAT_HOME/conf/Catalina" "$TOMCAT_HOME/lib"

# --- SFTP Reader stand-alone jar and run scripts in $SFTPREADER_DIR (/opt/sftpreader), as on demo3 ------------------
# Not started by the install: the WARs above do the reading. run.sh runs the jar for an instance (refused while that
# instance's WAR runs, or the feed would be processed twice) or one of its command-line utilities; runEmis.sh is
# demo3's name for "run.sh EMIS". Both source /opt/setenv.sh (JAVA_HOME, config DB). The jar's manifest Class-Path
# names the BouncyCastle jars without versions, so they go beside it; sftpreader.jar links to the release's jar.
install -d -m 2775 -o tomcat -g vhp "$SFTPREADER_DIR"
rm -f "$SFTPREADER_DIR"/sftpreader-*.jar "$SFTPREADER_DIR"/bc*.jar
sftp_rel=$(dirname "$(release_file "$REL_SFTPREADER" vhp-sftpreader.war)")
sftp_jar=$(release_file "$REL_SFTPREADER" 'sftpreader-*.jar')
install -m 0644 -o tomcat -g vhp "$sftp_jar" "$SFTPREADER_DIR/"
sftp_deps=$(unzip -p "$sftp_jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n '/^Class-Path:/,/^[A-Za-z-]*:/p' \
             | sed -e '/^Class-Path:/!{/^[A-Za-z-]*:/d}' -e 's/^Class-Path: //' -e 's/^ //' | tr -d '\n') || sftp_deps=""
[ -n "$sftp_deps" ] || die "cannot read the Class-Path of $(basename "$sftp_jar")'s manifest (it names the BouncyCastle jars)"
for dep in $sftp_deps; do
    [ -f "$sftp_rel/$dep" ] || die "$(basename "$sftp_jar") needs $dep beside it, and release $REL_SFTPREADER has no $dep"
    install -m 0644 -o tomcat -g vhp "$sftp_rel/$dep" "$SFTPREADER_DIR/"
done
ln -sfn "$(basename "$sftp_jar")" "$SFTPREADER_DIR/sftpreader.jar"
install -m 0755 -o root -g root "$HERE/templates/opt-setenv.sh" /opt/setenv.sh
for s in run.sh runEmis.sh; do install -m 0755 -o root -g vhp "$HERE/templates/sftpreader/$s" "$SFTPREADER_DIR/$s"; done
log "  $SFTPREADER_DIR: $(basename "$sftp_jar"), $(cd "$SFTPREADER_DIR" && ls bc*.jar | tr '\n' ' ')run.sh, runEmis.sh"

# --- demo panel: vhp-demo/demoROOT as Tomcat's ROOT (README "Demo panel"), and its BASIC-auth user ------------------
demo_credentials
[[ $DEMO_USER =~ ^[A-Za-z0-9._@-]+$ && $DEMO_PASSWORD =~ ^[A-Za-z0-9._-]+$ ]] \
    || die "the demo user name and passwords may only hold letters, digits and . _ - (they go into HTML and XML)"
rm -rf "$TOMCAT_HOME/webapps/ROOT" "$TOMCAT_HOME/work/Catalina/localhost/ROOT"
cp -r "$HERE/demoROOT" "$TOMCAT_HOME/webapps/ROOT"
for f in index.html demo-landing.jsp; do
    render "$HERE/demoROOT/$f" DEMO_USER DEMO_PASSWORD > "$TOMCAT_HOME/webapps/ROOT/$f"
done
chown -R tomcat:vhp "$TOMCAT_HOME/webapps/ROOT"; chmod -R g-w,o-rwx "$TOMCAT_HOME/webapps/ROOT"
cat > "$TOMCAT_HOME/conf/tomcat-users.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!-- Written by vhp-demo/install.sh (phase apps): the demo panel's user (ROOT webapp, BASIC auth). -->
<tomcat-users xmlns="http://tomcat.apache.org/xml" version="1.0">
  <role rolename="demo-user"/>
  <user username="$DEMO_USER" password="$DEMO_PASSWORD" roles="demo-user"/>
</tomcat-users>
EOF
chown tomcat:vhp "$TOMCAT_HOME/conf/tomcat-users.xml"; chmod 0640 "$TOMCAT_HOME/conf/tomcat-users.xml"
log "  ROOT (demo panel): user $DEMO_USER"
# The same login for the RabbitMQ management UI (password on stdin, off the command line).
rabbit_do=add_user
if rabbitmqctl list_users --silent | awk '{print $1}' | grep -qx "$DEMO_USER"; then rabbit_do=change_password; fi
printf '%s' "$DEMO_PASSWORD" | rabbitmqctl "$rabbit_do" "$DEMO_USER" >/dev/null
rabbitmqctl set_user_tags "$DEMO_USER" administrator >/dev/null
rabbitmqctl set_permissions -p / "$DEMO_USER" '.*' '.*' '.*' >/dev/null

systemctl start tomcat
log "Waiting for the webapps"
wait_for_http "$APP_URL/vhp-datasteward/public/system/health" 300 || warn "DataSteward health check failed (see $TOMCAT_HOME/logs)"
wait_for_http "$APP_URL/vhp-api/api/PostMessageAsync" 120 "401 405"  || warn "vhp-api does not answer as expected"
wait_for_http "$APP_URL/vhp-dds-ui/" 120                              || warn "DDS UI does not answer"
wait_for_http "$APP_URL/$IM_CONTEXT/api/config/api" 120 "401"         || warn "IM API does not answer 401 without a token"
for inst in $SFTP_INSTANCES; do
    wait_for_http "$APP_URL/vhp-sftpreader/$inst/" 120                || warn "SFTP Reader status page for $inst does not answer"
done

# --- queue readers: one process per queue, as user vhp, from $QUEUEREADER_HOME (/opt/queuereader, as on demo3) -------
# The release's jar with a queuereader.jar link (the units and scripts use the link), demo3's run scripts adapted to
# this box (templates/queuereader; README "Tools"), cache/ for the SNOMED cache (./cache/, the units' working
# folder) and kill/ for the kill, restart and exit files (common_config kill_file_location).
QR_DIR=$QUEUEREADER_HOME
install -d -m 2775 -o vhp -g vhp "$QR_DIR" "$QR_DIR/cache" "$QR_DIR/kill"
# The readers' temp folder: <home>/<app_id>_TMP (FileHelper.getTempDir). vhp's home, /opt/vhp, belongs to root.
install -d -m 2775 -o vhp -g vhp "$VHP_OPT/queuereader_TMP"
qr_jar=$(release_file "$REL_QUEUEREADER" 'eds-queuereader-*-jar-with-dependencies.jar')
rm -f "$QR_DIR"/eds-queuereader-*.jar
install -m 0644 -o vhp -g vhp "$qr_jar" "$QR_DIR/"
ln -sfn "$(basename "$qr_jar")" "$QR_DIR/queuereader.jar"
for s in "$HERE"/templates/queuereader/*.sh; do
    case "$(basename "$s")" in qr-env.sh) mode=0644 ;; *) mode=0755 ;; esac
    install -m "$mode" -o root -g vhp "$s" "$QR_DIR/"
done
# A kill file left from before would stop a reader as soon as it starts.
rm -f "$QUEUEREADER_DIR"/*.kill "$QUEUEREADER_DIR"/*.restart "$QUEUEREADER_DIR"/*.restart_quiet
# Installs before 2026-12-01 kept the jar in /opt/vhp/queuereader.
if [ -d "$VHP_OPT/queuereader" ]; then rm -rf "$VHP_OPT/queuereader"; log "  removed the old $VHP_OPT/queuereader"; fi
log "  $QR_DIR: $(basename "$qr_jar") (queuereader.jar), $(cd "$QR_DIR" && ls ./*.sh | sed 's|^\./||' | grep -v qr-env | tr '\n' ' ')"
install -m 0644 "$HERE/templates/vhp-queuereader@.service" /etc/systemd/system/vhp-queuereader@.service
systemctl daemon-reload
# Readers from an earlier run that the config no longer has.
for unit in $(systemctl list-units --all --plain --no-legend 'vhp-queuereader@*' | awk '{print $1}'); do
    q=${unit#vhp-queuereader@}; q=${q%.service}
    [[ " $QUEUE_READERS " == *" $q "* ]] || { systemctl disable --now "$unit" >/dev/null 2>&1 || true; log "  stopped $unit (no config row)"; }
done
# Heap: the unit's default is 512m (protocol, subscriber). By config id (any case): inbound* get 2g for large files,
# transform* 1g.
for q in $QUEUE_READERS; do
    d=/etc/systemd/system/vhp-queuereader@$q.service.d
    case "${q,,}" in
        inbound*)   heap=2g ;;
        transform*) heap=1g ;;
        *)          heap= ;;
    esac
    if [ -n "$heap" ]; then
        install -d -m 0755 "$d"
        cat > "$d/heap.conf" <<EOF
# Written by vhp-demo/install.sh (phase apps).
[Service]
Environment=QR_HEAP=$heap
EOF
    else
        rm -f "$d/heap.conf"
    fi
done
systemctl daemon-reload
for q in $QUEUE_READERS; do
    systemctl enable "vhp-queuereader@$q" >/dev/null 2>&1
    systemctl restart "vhp-queuereader@$q"
done
sleep 15
for q in $QUEUE_READERS; do
    systemctl is-active --quiet "vhp-queuereader@$q" || { journalctl -u "vhp-queuereader@$q" -n 30 --no-pager; warn "queue reader $q is not running"; }
done
