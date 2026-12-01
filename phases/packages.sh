# OS packages: JDK 21, MySQL 8.4 LTS (Oracle's APT repository; Ubuntu 24.04 only ships 8.0), RabbitMQ, nginx and tools.
# shellcheck shell=bash

export DEBIAN_FRONTEND=noninteractive

if [ ! -f /etc/apt/sources.list.d/mysql-8.4-lts.list ]; then
    log "Adding the MySQL 8.4 LTS APT repository"
    apt-get update -q
    apt-get install -y -q curl gnupg ca-certificates
    tmp=$(mktemp -d)
    curl -fsSL "$MYSQL_APT_KEY_URL" -o "$tmp/mysql.asc"
    fpr=$(gpg --show-keys --with-colons "$tmp/mysql.asc" | awk -F: '/^fpr/ {print $10; exit}')
    [ "$fpr" = "$MYSQL_APT_KEY_FPR" ] || die "MySQL signing key fingerprint is $fpr, expected $MYSQL_APT_KEY_FPR"
    gpg --dearmor < "$tmp/mysql.asc" > /usr/share/keyrings/mysql-apt.gpg
    chmod 0644 /usr/share/keyrings/mysql-apt.gpg   # apt reads it as the _apt user
    rm -rf "$tmp"
    echo "deb [signed-by=/usr/share/keyrings/mysql-apt.gpg] http://repo.mysql.com/apt/ubuntu noble mysql-8.4-lts" \
        > /etc/apt/sources.list.d/mysql-8.4-lts.list
fi

# A blank root password makes the package set up root with auth_socket (root on this host only, no password).
debconf-set-selections <<'EOF'
mysql-community-server mysql-community-server/root-pass password
mysql-community-server mysql-community-server/re-root-pass password
mysql-community-server mysql-server/default-auth-override select Use Strong Password Encryption (RECOMMENDED)
EOF

apt-get update -q
apt-get install -y -q \
    openjdk-21-jdk-headless mysql-server rabbitmq-server nginx \
    curl jq unzip zstd gnupg openssl python3 ca-certificates-java

java -version 2>&1 | head -1 | grep -q '"21' || die "java on PATH is not 21: $(java -version 2>&1 | head -1)"
mysqld --version | grep -q ' 8\.4\.' || die "MySQL is not 8.4: $(mysqld --version)"

# Service accounts: tomcat runs the webapps, vhp the queue readers; both are in group vhp, which owns the storage.
getent group vhp >/dev/null || groupadd --system vhp
id tomcat >/dev/null 2>&1 || useradd --system --gid vhp --home-dir "$TOMCAT_HOME" --shell /usr/sbin/nologin tomcat
id vhp    >/dev/null 2>&1 || useradd --system --gid vhp --home-dir "$VHP_OPT"     --shell /usr/sbin/nologin vhp
id casdoor >/dev/null 2>&1 || useradd --system --home-dir "$VHP_OPT/casdoor" --shell /usr/sbin/nologin casdoor

install -d -m 0755 "$VHP_OPT" "$DOWNLOADS"
install -d -m 2775 -o tomcat -g vhp "$VHP_VAR" "$VHP_VAR/shared" "$VHP_VAR/sftpreader" "$VHP_VAR/sftpreader/tmp" \
    "$VHP_VAR/drop" "$VHP_VAR/drop/$EMIS_ODS_CODE"
