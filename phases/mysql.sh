# MySQL 8.4: settings, databases, users and the config table. Root uses auth_socket (see packages).
# shellcheck shell=bash

cat > /etc/mysql/mysql.conf.d/vhp.cnf <<'EOF'
# VHP test system (vhp-demo/install.sh)
[mysqld]
bind-address = 127.0.0.1
mysqlx = OFF
# The config schema and the Endeavour dumps create triggers; binary logging would otherwise need SUPER for that.
log_bin_trust_function_creators = 1
# The EMIS transform loads its code, location and user files with LOAD DATA LOCAL INFILE.
local_infile = ON
# The Endeavour schemas and queries date from MySQL 5.7 (no ONLY_FULL_GROUP_BY, zero dates in old dumps).
sql_mode = STRICT_TRANS_TABLES,NO_ENGINE_SUBSTITUTION
max_allowed_packet = 256M
innodb_buffer_pool_size = 1G
max_connections = 500
character-set-server = utf8mb4
EOF
systemctl enable mysql >/dev/null 2>&1 || true
systemctl restart mysql
for i in $(seq 1 30); do mysql_root -e 'SELECT 1' >/dev/null 2>&1 && break; sleep 2; done
mysql_root -e 'SELECT 1' >/dev/null || die "cannot connect to MySQL as root over the socket"

# database | user that owns it
DBS=(
    "config|vhp_config"
    "datasteward|vhp_datasteward_app"
    "sftpreader|vhp_sftpreader"
    "information_model|vhp_im"
    "casdoor|casdoor"
    "admin|vhp_core" "audit|vhp_core" "eds|vhp_core" "ehr|vhp_core" "publisher_transform|vhp_core"
    "publisher_common|vhp_core" "subscriber_transform_demo_compass|vhp_core" "demo_compass|vhp_core" "reference|vhp_core"
)
pw_for() {
    case "$1" in
        vhp_config) echo "$PW_MYSQL_CONFIG" ;;          vhp_core) echo "$PW_MYSQL_CORE" ;;
        vhp_datasteward_app) echo "$PW_MYSQL_DATASTEWARD" ;; vhp_sftpreader) echo "$PW_MYSQL_SFTPREADER" ;;
        vhp_im) echo "$PW_MYSQL_IM" ;;                  casdoor) echo "$PW_MYSQL_CASDOOR" ;;
    esac
}

{
    echo "CREATE DATABASE IF NOT EXISTS vhp_install;"
    echo "CREATE TABLE IF NOT EXISTS vhp_install.loaded (item VARCHAR(255) PRIMARY KEY, loaded_at DATETIME DEFAULT CURRENT_TIMESTAMP);"
    for user in vhp_config vhp_core vhp_datasteward_app vhp_sftpreader vhp_im casdoor; do
        pw=$(pw_for "$user")
        echo "CREATE USER IF NOT EXISTS '$user'@'localhost' IDENTIFIED BY '$pw';"
        echo "CREATE USER IF NOT EXISTS '$user'@'127.0.0.1' IDENTIFIED BY '$pw';"
        echo "ALTER USER '$user'@'localhost' IDENTIFIED BY '$pw';"
        echo "ALTER USER '$user'@'127.0.0.1' IDENTIFIED BY '$pw';"
    done
    for entry in "${DBS[@]}"; do
        IFS='|' read -r db user <<<"$entry"
        echo "CREATE DATABASE IF NOT EXISTS \`$db\` CHARACTER SET utf8mb4;"
        echo "GRANT ALL PRIVILEGES ON \`$db\`.* TO '$user'@'localhost', '$user'@'127.0.0.1';"
    done
    # Work tables of the EMIS imports (core ConnectionManager.generateTempTableName: tmp.`...`).
    echo "CREATE DATABASE IF NOT EXISTS tmp CHARACTER SET utf8mb4;"
    echo "GRANT ALL PRIVILEGES ON tmp.* TO 'vhp_core'@'localhost', 'vhp_core'@'127.0.0.1';"
    # The DDS UI's Config Manager edits config rows as the config user.
    echo "FLUSH PRIVILEGES;"
} | mysql_root

# The config table (Endeavour ConfigManager/database/config-database/mySQL/schema/V1.0-schema.sql, without the
# history triggers, which a test system doesn't need).
mysql_db config <<'EOF'
CREATE TABLE IF NOT EXISTS config (
    app_id      VARCHAR(100) NOT NULL,
    config_id   VARCHAR(100) NOT NULL,
    config_data TEXT NOT NULL,
    CONSTRAINT config_config_app_id_config_id_pk PRIMARY KEY (app_id, config_id)
);
EOF

# Every Java process gets the config DB from these four variables (Tomcat setenv.sh, queue reader units).
umask 027
# Single quotes: Tomcat's setenv.sh sources this file (an unquoted & would end the line there) and systemd reads it
# as an EnvironmentFile; both strip them.
cat > "$VHP_ETC/config-db.env" <<EOF
CONFIG_JDBC_URL='jdbc:mysql://127.0.0.1:3306/config?useSSL=false&allowPublicKeyRetrieval=true'
CONFIG_JDBC_USERNAME='vhp_config'
CONFIG_JDBC_PASSWORD='$PW_MYSQL_CONFIG'
CONFIG_JDBC_CLASS='com.mysql.cj.jdbc.Driver'
EOF
chgrp vhp "$VHP_ETC/config-db.env"; chmod 0640 "$VHP_ETC/config-db.env"
chgrp vhp "$VHP_ETC"; chmod 0750 "$VHP_ETC"
umask 022
log "MySQL ready: $(mysqld --version | awk '{print $3}')"
