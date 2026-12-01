# Tomcat 11 on Java 21, on 127.0.0.1:8080 behind nginx. The webapps and the Casdoor valve are added in phase apps.
# shellcheck shell=bash

TOMCAT_DIR=/opt/apache-tomcat-$TOMCAT_VERSION
if [ ! -f "$TOMCAT_DIR/bin/catalina.sh" ]; then
    log "Downloading Tomcat $TOMCAT_VERSION"
    tmp=$(mktemp -d)
    curl -fsSL "https://archive.apache.org/dist/tomcat/tomcat-11/v$TOMCAT_VERSION/bin/apache-tomcat-$TOMCAT_VERSION.tar.gz" -o "$tmp/tomcat.tgz"
    echo "$TOMCAT_SHA512  $tmp/tomcat.tgz" | sha512sum -c --quiet - || die "Tomcat download checksum mismatch"
    tar -xzf "$tmp/tomcat.tgz" -C /opt
    rm -rf "$tmp"
    # Only our webapps: no ROOT, docs, examples or manager.
    rm -rf "$TOMCAT_DIR"/webapps/*
fi
ln -sfn "$TOMCAT_DIR" "$TOMCAT_HOME"

# server.xml: HTTP connector on localhost only, no AJP; the RemoteIpValve makes the apps see https://$VHP_HOSTNAME
# (nginx's X-Forwarded-* headers), so redirect and callback URLs come out right.
python3 - "$TOMCAT_DIR/conf/server.xml" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p, encoding="utf-8").read()
s = re.sub(r'<Connector port="8080"[^>]*/>',
           '<Connector port="8080" address="127.0.0.1" protocol="HTTP/1.1" connectionTimeout="20000" '
           'maxPostSize="536870912" relaxedQueryChars="{}|" />', s, count=1)
s = re.sub(r'\s*<!--\s*<Connector protocol="AJP.*?-->', '', s, flags=re.S)
if 'RemoteIpValve' not in s:
    s = s.replace('</Host>',
        '  <Valve className="org.apache.catalina.valves.RemoteIpValve" remoteIpHeader="X-Forwarded-For" '
        'protocolHeader="X-Forwarded-Proto" portHeader="X-Forwarded-Port" internalProxies="127\\.0\\.0\\.1" />\n      </Host>', 1)
open(p, "w", encoding="utf-8").write(s)
PY
grep -q 'address="127.0.0.1"' "$TOMCAT_DIR/conf/server.xml" || die "could not set the Tomcat connector address"

cat > "$TOMCAT_DIR/bin/setenv.sh" <<'EOF'
# VHP test system: the config DB connection for every webapp, from /etc/vhp/config-db.env.
set -a; . /etc/vhp/config-db.env; set +a
CATALINA_OPTS="$CATALINA_OPTS -Xms1g -Xmx3g -Djava.awt.headless=true -Dfile.encoding=UTF-8"
EOF
chmod 0755 "$TOMCAT_DIR/bin/setenv.sh"
install -d "$TOMCAT_DIR/conf/Catalina/localhost"
chown -R tomcat:vhp "$TOMCAT_DIR"
chmod -R g-w,o-rwx "$TOMCAT_DIR/conf"

install -m 0644 "$HERE/templates/tomcat.service" /etc/systemd/system/tomcat.service
systemctl daemon-reload
systemctl enable tomcat >/dev/null 2>&1
log "Tomcat $TOMCAT_VERSION installed in $TOMCAT_DIR (started in phase apps)"
