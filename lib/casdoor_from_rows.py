#!/usr/bin/env python3
"""Writes Casdoor's init_data.json to stdout for populate mode without CASDOOR_EXPORT: the applications and users the
config rows name (from populate.py plan, after rotation, so with this box's client ids and secrets) plus the roles
and redirect paths in templates/casdoor-demo.json. Every user gets DEMO_PASSWORD, except ADMIN_USER: PW_ADMIN_USER.

  python3 lib/casdoor_from_rows.py <populate-plan.json> <casdoor-demo.json>

Environment: DEMO_PASSWORD, PW_ADMIN_USER, APP_URL, ADMIN_USER, ADMIN_EMAIL.
"""
import json
import os
import sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
plan = json.load(open(sys.argv[1], encoding="utf-8"))
demo = json.load(open(sys.argv[2], encoding="utf-8"))
here = os.path.dirname(os.path.abspath(__file__))
defaults = json.load(open(os.path.join(here, "..", "templates", "casdoor-defaults.json"), encoding="utf-8"))
env = os.environ
password, admin_password, app_url = env["DEMO_PASSWORD"], env["PW_ADMIN_USER"], env["APP_URL"]
admin, admin_email = env.get("ADMIN_USER", "vhp-admin"), env.get("ADMIN_EMAIL", "vhp-admin@invalid")
LOCAL_URL = "https://127.0.0.1"   # people also open a box on their own machine by its address (Docker)
ORG = demo.get("organization", "voror")

apps = []
for a in plan["apps"]:
    app = dict(defaults["application"])
    app.update({
        "owner": "admin", "name": a["name"], "displayName": a["name"], "organization": ORG,
        "clientId": a["client_id"], "clientSecret": a["client_secret"], "cert": "cert-built-in",
        "enablePassword": True, "enableSignUp": False, "providers": [], "tokenFormat": "JWT", "expireInHours": 8,
        "grantTypes": ["authorization_code", "password", "refresh_token", "client_credentials"],
        "redirectUris": [o + p for o in (app_url, LOCAL_URL) for p in demo.get("redirectPaths", {}).get(a["name"], [])],
        "homepageUrl": app_url + "/",
    })
    apps.append(app)
first_app = apps[0]["name"] if apps else ""

names = list(dict.fromkeys(plan["casdoor_users"] + demo.get("extraUsers", []) + [admin]))
users = []
for n in names:
    u = dict(defaults["user"])
    u.update({"owner": ORG, "name": n, "type": "normal-user", "password": admin_password if n == admin else password, "displayName": n,
              "email": admin_email if n == admin else f"{n}@invalid", "phone": "", "countryCode": "GB",
              "isAdmin": n == admin, "signupApplication": first_app})
    users.append(u)

unknown = set()
roles = []
for role, members in demo.get("roles", {}).items():
    members = [admin if m == "ADMIN" else m for m in members]
    unknown.update(m for m in members if m not in names)
    roles.append({"owner": ORG, "name": role, "displayName": role, "isEnabled": True, "roles": [],
                  "users": [f"{ORG}/{m}" for m in members if m in names]})
if unknown:
    print(f"casdoor_from_rows: role members that no row or extraUsers names, left out: {sorted(unknown)}",
          file=sys.stderr)

json.dump({"applications": apps, "users": users, "roles": roles}, sys.stdout, indent=2)
