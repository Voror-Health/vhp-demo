# Sourced by the scripts in /opt/queuereader (vhp-demo/install.sh, phase apps). Not run on its own.
# JAVA_HOME and the config DB (CONFIG_JDBC_*) come from /opt/setenv.sh; the queue readers this box runs and their kill
# folder from /etc/vhp/layout.env (phase config). Run the scripts with sudo: both files are root / group vhp only.
QR_HOME="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
QR_JAR="$QR_HOME/queuereader.jar"
if [ -f /opt/setenv.sh ]; then . /opt/setenv.sh; fi
if [ -r /etc/vhp/layout.env ]; then . /etc/vhp/layout.env; fi
KILL_DIR="${QUEUEREADER_DIR:-$QR_HOME/kill}"
JAVA_OPTS=(-XX:+UseG1GC -XX:+HeapDumpOnOutOfMemoryError -XX:+CrashOnOutOfMemoryError -XX:-OmitStackTraceInFastThrow)

# qr_known <config id>: is it one of this box's readers (vhp-queuereader@<config id>)?
qr_known() {
    [[ " ${QUEUE_READERS:-} " == *" $1 "* ]]
}

# qr_java <java args...>: runs Java as user vhp (as the units do), keeping the exported CONFIG_JDBC_* (runuser without
# --login keeps the environment, so the password never goes on a command line).
qr_java() {
    if [ -z "${JAVA_HOME:-}" ] || [ -z "${CONFIG_JDBC_URL:-}" ]; then
        echo "ERROR: JAVA_HOME / CONFIG_JDBC_URL not set (/opt/setenv.sh reads /etc/vhp/config-db.env; run with sudo)"
        exit 1
    fi
    cd "$QR_HOME" || exit 1   # the SNOMED cache is ./cache/
    if [ "$(id -u)" = 0 ]; then exec runuser -u vhp -- "$JAVA_HOME/bin/java" "$@"; fi
    exec "$JAVA_HOME/bin/java" "$@"
}

# qr_signal <config id> <kill|restart|restart_quiet>: the reader stops (or restarts) after its current message.
qr_signal() {
    install -d -m 2775 -o vhp -g vhp "$KILL_DIR"
    install -m 0664 -o vhp -g vhp /dev/null "$KILL_DIR/$1.$2"
}
