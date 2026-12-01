#!/usr/bin/env python3
"""Writes Casdoor's init_data.json to stdout from an export made by tools/casdoor-export.sh (README "Casdoor from
demo3"). Used by phase casdoor when CASDOOR_EXPORT is set, instead of lib/casdoor_init.py.

  python3 lib/casdoor_from_export.py <export.json>

Environment:
  CASDOOR_USER_PASSWORD  required: the password every exported user gets (Casdoor never exports passwords; the
                         demo's users all share one test password)
  DEMO_HOST_MAP          optional: "old=new old2=new2", replaced in every string (redirect URIs, home pages, the
                         organisation's website...), in the order given; the same map populate mode applies to
                         Dev-Populate.sql. E.g.
                         "demo3auth.example.net:8444=vhp-test.example.org:8443 demo3.example.net:8443=vhp-test.example.org"

Each user's Casdoor id is written too, but Casdoor ignores it on import and makes a new one (v4.26.0), so phase
casdoor puts the exported ids back in the casdoor database afterwards (DataSteward's User Manager rows and the tokens'
"sub" use them). Applications keep their client ids and secrets, which the config rows (Dev-Populate.sql) name.
"""
import json
import os
import sys

if len(sys.argv) != 2:
    sys.exit(__doc__)
export = json.load(open(sys.argv[1], encoding="utf-8"))
password = os.environ.get("CASDOOR_USER_PASSWORD", "")
if not password:
    sys.exit("casdoor_from_export: CASDOOR_USER_PASSWORD is not set")

host_map = []
for pair in os.environ.get("DEMO_HOST_MAP", "").split():
    old, sep, new = pair.partition("=")
    if not sep or not old:
        sys.exit(f"casdoor_from_export: DEMO_HOST_MAP entry {pair!r} is not old=new")
    host_map.append((old, new))


def rewrite(value):
    if isinstance(value, str):
        for old, new in host_map:
            value = value.replace(old, new)
        return value
    if isinstance(value, list):
        return [rewrite(v) for v in value]
    if isinstance(value, dict):
        return {k: rewrite(v) for k, v in value.items()}
    return value


org = export.get("organization")
if not isinstance(org, dict) or not org.get("name"):
    sys.exit("casdoor_from_export: the export has no organization (was it made by tools/casdoor-export.sh?)")

users = []
for u in export.get("users") or []:
    u = dict(u)
    # Casdoor returns "***" or a hash it can't take back; a plain password is hashed with the organisation's
    # passwordType when the user is created.
    u["password"] = password
    u["passwordSalt"] = ""
    users.append(u)

data = {
    "organizations": [org],
    "applications": export.get("applications") or [],
    "users": users,
    "roles": export.get("roles") or [],
    "permissions": export.get("permissions") or [],
    "groups": export.get("groups") or [],
    "certs": export.get("certs") or [],
    "providers": export.get("providers") or [],
}
data = rewrite(data)
# Passwords are never host-rewritten.
for u in data["users"]:
    u["password"] = password

left = [old for old, _ in host_map if old in json.dumps(data)]
if left:
    print(f"casdoor_from_export: still found after rewriting: {left}", file=sys.stderr)
json.dump(data, sys.stdout, indent=2)
