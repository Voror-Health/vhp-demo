#!/usr/bin/env bash
# Exports one Casdoor organisation (default voror) from a running Casdoor, such as demo3's, to a JSON file. The
# install turns that file into the new Casdoor's init_data.json (CASDOOR_EXPORT in test-system.env; README "Casdoor
# from demo3"). Needs curl and jq; it can run on any machine that reaches the Casdoor.
#
#   CASDOOR_TOKEN=<access token of a built-in admin> ./tools/casdoor-export.sh https://demo3auth.example:8444 casdoor-export.json
#   CASDOOR_CLIENT_ID=... CASDOOR_CLIENT_SECRET=... ./tools/casdoor-export.sh <casdoor url> <out file> [organisation]
#
# The client id and secret are those of an application in the built-in organisation (app-built-in), whose API
# rights cover every organisation. Set CASDOOR_INSECURE=1 if the Casdoor has a self-signed certificate.
#
# What it writes: the organisation, its applications (with client secrets), users (Casdoor never returns
# passwords; the install sets them), roles, permissions, groups, and any non-default certificates and providers the
# applications use. The file holds client secrets and the users' details: keep it chmod 600 and out of public places.
set -euo pipefail

[ $# -ge 2 ] || { sed -n '2,13p' "$0"; exit 1; }
URL=${1%/}; OUT=$2; ORG=${3:-voror}
command -v jq >/dev/null || { echo "jq is required" >&2; exit 1; }

# The credentials go to curl in a config file on a pipe, never on a command line.
api() {
    local path=$1 insecure=() auth
    [ "${CASDOOR_INSECURE:-}" = 1 ] && insecure=(-k)
    if [ -n "${CASDOOR_TOKEN:-}" ]; then
        auth=$(printf 'header = "Authorization: Bearer %s"\n' "$CASDOOR_TOKEN")
    elif [ -n "${CASDOOR_CLIENT_ID:-}" ] && [ -n "${CASDOOR_CLIENT_SECRET:-}" ]; then
        auth=$(printf 'user = "%s:%s"\n' "$CASDOOR_CLIENT_ID" "$CASDOOR_CLIENT_SECRET")
    else
        echo "set CASDOOR_TOKEN, or CASDOOR_CLIENT_ID and CASDOOR_CLIENT_SECRET" >&2; exit 1
    fi
    local body
    body=$(curl -fsS "${insecure[@]}" -K <(printf '%s\n' "$auth") "$URL/api/$path") \
        || { echo "GET /api/$path failed" >&2; return 1; }
    # Casdoor answers {"status":"ok","data":...}, or {"status":"error","msg":...}; older builds return the bare data.
    if jq -e 'type == "object" and has("status")' >/dev/null <<<"$body"; then
        jq -e '.status == "ok"' >/dev/null <<<"$body" \
            || { echo "GET /api/$path: $(jq -r '.msg' <<<"$body")" >&2; return 1; }
        jq '.data' <<<"$body"
    else
        printf '%s\n' "$body"
    fi
}
list() { api "$1" | jq 'if . == null then [] else . end'; }

echo "Exporting organisation $ORG from $URL"
org=$(api "get-organization?id=admin/$ORG")
[ "$org" != null ] || { echo "no organisation admin/$ORG (or these credentials can't read it)" >&2; exit 1; }
apps=$(list "get-applications?owner=admin" | jq --arg o "$ORG" 'map(select(.organization == $o))')
users=$(list "get-users?owner=$ORG")
roles=$(list "get-roles?owner=$ORG")
permissions=$(list "get-permissions?owner=$ORG")
groups=$(list "get-groups?owner=$ORG" 2>/dev/null || echo '[]')   # not in older Casdoor builds

# Certificates and providers the applications name, other than the ones every new Casdoor creates itself.
certs='[]'
for name in $(jq -r '[.[].cert // empty] | unique | .[] | select(. != "cert-built-in")' <<<"$apps"); do
    certs=$(jq --argjson c "$(api "get-cert?id=admin/$name")" '. + [$c]' <<<"$certs")
done
providers='[]'
for name in $(jq -r '[.[].providers[]?.name // empty] | unique | .[] | select(. != "provider_captcha_default")' <<<"$apps"); do
    p=$(api "get-provider?id=admin/$name" || echo null)
    [ "$p" = null ] && { echo "  warning: provider $name not found; left out" >&2; continue; }
    providers=$(jq --argjson p "$p" '. + [$p]' <<<"$providers")
done

umask 077
jq -n --arg url "$URL" --arg at "$(date -Is)" --argjson org "$org" --argjson apps "$apps" --argjson users "$users" \
      --argjson roles "$roles" --argjson permissions "$permissions" --argjson groups "$groups" \
      --argjson certs "$certs" --argjson providers "$providers" \
      '{source: $url, exportedAt: $at, organization: $org, applications: $apps, users: $users, roles: $roles,
        permissions: $permissions, groups: $groups, certs: $certs, providers: $providers}' > "$OUT"
jq -r '"Wrote \(input_filename): \(.applications | length) applications, \(.users | length) users, " +
       "\(.roles | length) roles, \(.permissions | length) permissions, \(.groups | length) groups, " +
       "\(.certs | length) certificates, \(.providers | length) providers"' "$OUT"
jq -r '"  applications: " + ([.applications[].name] | join(" ")), "  roles: " + ([.roles[].name] | join(" "))' "$OUT"
