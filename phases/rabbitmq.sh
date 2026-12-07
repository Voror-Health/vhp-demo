# RabbitMQ: a vhp user, the management plugin, and the Vhp* exchanges, queues and bindings. The platform declares
# exchanges on first publish and queues when a reader starts but never binds them, so everything is declared here,
# with the alternate-exchange argument the code uses (a mismatch fails the first publish with PRECONDITION_FAILED).
# shellcheck shell=bash

# TLS as well (AMQP 5671 on this host only, management 15671 open to the network), with the
# host's certificate: demo3's config rows (populate mode) use them. RabbitMQ runs as rabbitmq, so it gets its own copy
# of the key.
install -d -m 0750 -o rabbitmq -g rabbitmq /etc/rabbitmq/tls
install -m 0644 -o rabbitmq -g rabbitmq "$VHP_ETC/tls/ca.crt" "$VHP_ETC/tls/server.crt" /etc/rabbitmq/tls/
install -m 0600 -o rabbitmq -g rabbitmq "$VHP_ETC/tls/server.key" /etc/rabbitmq/tls/
cat > /etc/rabbitmq/rabbitmq.conf <<'EOF'
# VHP test system: listen on this host only.
listeners.tcp.default = 127.0.0.1:5672
listeners.ssl.default = 127.0.0.1:5671
ssl_options.cacertfile = /etc/rabbitmq/tls/ca.crt
ssl_options.certfile = /etc/rabbitmq/tls/server.crt
ssl_options.keyfile = /etc/rabbitmq/tls/server.key
ssl_options.verify = verify_none
ssl_options.fail_if_no_peer_cert = false
ssl_options.versions.1 = tlsv1.3
ssl_options.versions.2 = tlsv1.2
management.tcp.ip = 127.0.0.1
management.tcp.port = 15672
# The management UI over HTTPS on every interface, as on demo3 (the demo panel uses nginx's /rabbitmq/).
management.ssl.ip = 0.0.0.0
management.ssl.port = 15671
management.ssl.cacertfile = /etc/rabbitmq/tls/ca.crt
management.ssl.certfile = /etc/rabbitmq/tls/server.crt
management.ssl.keyfile = /etc/rabbitmq/tls/server.key
EOF
# No delivery acknowledgement timeout. A queue reader acks a message only when its pipeline has finished, and an EMIS
# bulk can take longer than RabbitMQ's default 30 minutes (the 8.1 bulk took 42 minutes on 2026-12-04). On timeout
# RabbitMQ closes the channel and requeues the message; the reader keeps running but consumes nothing more, and its
# late ack fails with "PRECONDITION_FAILED - delivery acknowledgement on channel 1 timed out". rabbitmq.conf cannot
# say "no timeout", so it is set to undefined here.
cat > /etc/rabbitmq/advanced.config <<'EOF'
[{rabbit, [{consumer_timeout, undefined}]}].
EOF
chown rabbitmq:rabbitmq /etc/rabbitmq/advanced.config
rabbitmq-plugins enable --quiet rabbitmq_management
systemctl enable rabbitmq-server >/dev/null 2>&1 || true
systemctl restart rabbitmq-server
rabbitmqctl await_startup --timeout 120 >/dev/null

# With no password argument rabbitmqctl reads it from stdin, which keeps it off the command line.
if rabbitmqctl list_users --silent | awk '{print $1}' | grep -qx vhp; then
    printf '%s' "$PW_RABBIT" | rabbitmqctl change_password vhp >/dev/null
else
    printf '%s' "$PW_RABBIT" | rabbitmqctl add_user vhp >/dev/null
fi
rabbitmqctl set_user_tags vhp administrator >/dev/null
rabbitmqctl set_permissions -p / vhp '.*' '.*' '.*' >/dev/null
rabbitmqctl list_users --silent | awk '{print $1}' | grep -qx guest && rabbitmqctl delete_user guest >/dev/null

wait_for_http http://127.0.0.1:15672/ 60 || die "RabbitMQ management did not start"
curl -fsS -K <(printf 'user = "vhp:%s"\n' "$PW_RABBIT") http://127.0.0.1:15672/cli/rabbitmqadmin -o /usr/local/bin/rabbitmqadmin
chmod 0755 /usr/local/bin/rabbitmqadmin
cat > /root/.rabbitmqadmin.conf <<EOF
[default]
hostname = 127.0.0.1
port = 15672
username = vhp
password = $PW_RABBIT
EOF
chmod 0600 /root/.rabbitmqadmin.conf

if [ -n "${POPULATE_SQL:-}" ]; then
    log "RabbitMQ ready (TLS on 5671 and 15671); populate mode declares its users, exchanges and queues in phase config"
    return 0
fi
rmq() { rabbitmqadmin -c /root/.rabbitmqadmin.conf "$@" >/dev/null; }
for x in VhpInbound VhpProtocol VhpTransform VhpSubscriber; do
    rmq declare exchange name="$x" type=topic durable=true arguments="{\"alternate-exchange\":\"$x-DLE\"}"
    rmq declare exchange name="$x-DLE" type=fanout durable=true
    rmq declare queue name="$x-DLQ" durable=true
    rmq declare binding source="$x-DLE" destination="$x-DLQ"
    rmq declare queue name="$x-All" durable=true
    rmq declare binding source="$x" destination="$x-All" routing_key=All
done
log "RabbitMQ ready: exchanges VhpInbound/Protocol/Transform/Subscriber, queues <exchange>-All and -DLQ"
