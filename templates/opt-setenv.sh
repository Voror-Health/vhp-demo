#!/bin/bash
# /opt/setenv.sh (vhp-demo/install.sh, phase apps), as on demo3: sourced by /opt/sftpreader/run*.sh. JAVA_HOME and the
# config DB variables, read from /etc/vhp/config-db.env (root and group vhp only), so no password is kept here.
export JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
if [ -r /etc/vhp/config-db.env ]; then
  set -a; . /etc/vhp/config-db.env; set +a
fi
