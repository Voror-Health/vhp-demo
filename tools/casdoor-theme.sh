#!/usr/bin/env bash
# Gives an installed box's Casdoor sign-in page the VHP look (README "Casdoor sign-in page"), or re-applies it after
# templates/casdoor-brand/ changed. A new install does this itself (casdoor_seed in lib/common.sh). Adds nginx's
# /vhp-brand/ location if this box's nginx config predates it, then writes the theme into every application and
# organisation outside built-in and restarts Casdoor. Users, roles and secrets are not touched.
#
#   sudo ./tools/casdoor-theme.sh [--env FILE]
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
. "$HERE/lib/common.sh"

ENV_FILE=$HERE/test-system.env
while [ $# -gt 0 ]; do
    case "$1" in
        --env) ENV_FILE=$2; shift 2 ;;
        -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
        *) die "unknown argument $1" ;;
    esac
done
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
[ -f "$ENV_FILE" ] || die "no $ENV_FILE (pass --env)"
set -a; . "$ENV_FILE"; set +a
[ -n "${VHP_HOSTNAME:-}" ] || die "VHP_HOSTNAME is not set in $ENV_FILE"
export CASDOOR_URL="https://$VHP_HOSTNAME:8443"

conf=/etc/nginx/sites-available/vhp
if ! grep -q 'location /vhp-brand/' "$conf" 2>/dev/null; then
    log "Adding /vhp-brand/ to $conf"
    TLS=$VHP_ETC/tls; export TLS
    cp "$conf" "$conf.bak-$(date +%Y%m%d%H%M%S)"
    render "$HERE/templates/nginx-vhp.conf" VHP_HOSTNAME TLS > "$conf"
    nginx -t
    systemctl reload nginx
fi

casdoor_theme
log "Open $CASDOOR_URL/login/voror (or any app's sign-in) to see it"
