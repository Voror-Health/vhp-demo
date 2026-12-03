# A local CA and a server certificate for $VHP_HOSTNAME, used by nginx for the apps (443) and Casdoor (8443).
# The CA goes into the system trust store, which ca-certificates-java copies into Java's cacerts, so the apps'
# own HTTPS calls (to Casdoor, DataSteward, the messaging API, the IM) trust it without per-app truststores.
# shellcheck shell=bash

TLS=$VHP_ETC/tls
install -d -m 0750 "$TLS"

if [ ! -f "$TLS/ca.crt" ]; then
    log "Creating the test CA"
    openssl req -x509 -newkey rsa:4096 -nodes -days 3650 -sha256 \
        -keyout "$TLS/ca.key" -out "$TLS/ca.crt" -subj "/CN=VHP test CA ($VHP_HOSTNAME)"
    chmod 0600 "$TLS/ca.key"
fi

if [ ! -f "$TLS/server.crt" ] || ! openssl x509 -in "$TLS/server.crt" -noout -ext subjectAltName 2>/dev/null | grep -q "DNS:$VHP_HOSTNAME"; then
    log "Creating the server certificate for $VHP_HOSTNAME"
    openssl req -newkey rsa:2048 -nodes -keyout "$TLS/server.key" -out "$TLS/server.csr" -subj "/CN=$VHP_HOSTNAME"
    printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n' "$VHP_HOSTNAME" > "$TLS/server.ext"
    openssl x509 -req -in "$TLS/server.csr" -CA "$TLS/ca.crt" -CAkey "$TLS/ca.key" -CAcreateserial \
        -days 825 -sha256 -extfile "$TLS/server.ext" -out "$TLS/server.crt"
    chmod 0600 "$TLS/server.key"   # nginx reads its key as root, before dropping to www-data
fi
# The CA certificate is public: nginx serves it so clients can install it.
install -d -m 0755 /var/www/vhp
install -m 0644 "$TLS/ca.crt" /var/www/vhp/vhp-test-ca.crt

cp "$TLS/ca.crt" /usr/local/share/ca-certificates/vhp-test-ca.crt
update-ca-certificates >/dev/null
ca_fp=$(openssl x509 -in "$TLS/ca.crt" -noout -fingerprint -sha256 | cut -d= -f2)
keytool -list -cacerts -storepass changeit 2>/dev/null | grep -q "$ca_fp" \
    || die "the test CA is not in Java's cacerts after update-ca-certificates; Java HTTPS calls to $VHP_HOSTNAME would fail"

# The apps call each other at https://$VHP_HOSTNAME. Resolve it to this host whatever DNS says.
if ! grep -qE "^127\.0\.0\.1\s+.*\b$VHP_HOSTNAME\b" /etc/hosts; then
    echo "127.0.0.1 $VHP_HOSTNAME   # added by VHP test-system install" >> /etc/hosts
fi

# Docker writes a new /etc/hosts each time a container starts: put the line back before the services need it.
if [ "$(systemd-detect-virt -c 2>/dev/null || true)" != none ]; then
    cat > /etc/systemd/system/vhp-hosts.service <<EOF
[Unit]
Description=VHP test system host name in /etc/hosts
Before=nginx.service casdoor.service tomcat.service rabbitmq-server.service
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'grep -qF "127.0.0.1 $VHP_HOSTNAME" /etc/hosts || echo "127.0.0.1 $VHP_HOSTNAME   # added by VHP test-system install" >> /etc/hosts'
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
    systemctl enable vhp-hosts >/dev/null 2>&1
fi

# nginx: apps on 443 (Tomcat 127.0.0.1:8080), Casdoor on 8443 (127.0.0.1:8000), port 80 redirects.
export TLS
render "$HERE/templates/nginx-vhp.conf" VHP_HOSTNAME TLS > /etc/nginx/sites-available/vhp
ln -sf /etc/nginx/sites-available/vhp /etc/nginx/sites-enabled/vhp
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable --now nginx
systemctl reload nginx
log "Clients need $TLS/ca.crt (also at $APP_URL/vhp-test-ca.crt) to trust the site"
