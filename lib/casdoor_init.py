#!/usr/bin/env python3
"""Writes Casdoor's init_data.json for the VHP test system to stdout.

One organisation (voror) and ONE application (vhp) for every webapp: the valves introspect with the application in
their auth row, and service tokens come from the same application, so nothing depends on Casdoor accepting a token
from another application (docs/casdoor-app-tokens-and-roles.md lists that as unchecked). Service-to-service calls use
service users with the password grant, as decided for VHP.

Reads its settings from the environment (install.sh exports test-system.env and secrets.env).
"""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
defaults = json.load(open(os.path.join(here, "..", "templates", "casdoor-defaults.json"), encoding="utf-8"))
env = os.environ
ORG = "voror"
APP = "vhp"
app_url = env["APP_URL"]

org = dict(defaults["organization"])
org.update({
    "owner": "admin", "name": ORG, "displayName": "Voror Health (test)", "websiteUrl": app_url,
    "passwordType": "bcrypt", "defaultApplication": APP, "defaultTokenFormat": "JWT",
    "enableSoftDeletion": False, "isProfilePublic": False,
})

if env.get("CASDOOR_ORG_ONLY"):
    # Populate mode without an export: the organisation now; its applications, users and roles come from the config
    # rows in phase config (lib/casdoor_from_rows.py).
    org["defaultApplication"] = ""
    json.dump({"organizations": [org]}, sys.stdout, indent=2)
    sys.exit(0)

app = dict(defaults["application"])
app.update({
    "owner": "admin", "name": APP, "displayName": "VHP test system", "organization": ORG,
    "homepageUrl": app_url + "/vhp-dds-ui/", "cert": "cert-built-in",
    "clientId": env["CASDOOR_CLIENT_ID"], "clientSecret": env["PW_CASDOOR_CLIENT_SECRET"],
    "enablePassword": True, "enableSignUp": False, "providers": [],
    "grantTypes": ["authorization_code", "password", "refresh_token", "client_credentials"],
    "redirectUris": [o + p for o in (app_url, "https://127.0.0.1") for p in (
        "/vhp-datasteward/callback", "/vhp-dds-ui/callback", "/vhp-sftpreader/", "/vhp-information-model/")],
    "tokenFormat": "JWT", "expireInHours": 8,
})


def user(name, password, display, email, is_admin=False):
    u = dict(defaults["user"])
    u.update({
        "owner": ORG, "name": name, "type": "normal-user", "password": password, "displayName": display,
        "email": email, "phone": "", "countryCode": "GB", "isAdmin": is_admin, "signupApplication": APP,
    })
    return u


admin = env["ADMIN_USER"]
users = [
    user("svc-sftpreader", env["PW_SVC_SFTPREADER"], "SFTP Reader service", "svc-sftpreader@invalid"),
    user("svc-messaging-api", env["PW_SVC_MESSAGING_API"], "Messaging API service", "svc-messaging-api@invalid"),
    user("svc-queuereader", env["PW_SVC_QUEUEREADER"], "Queue reader service", "svc-queuereader@invalid"),
    user("svc-dds-ui", env["PW_SVC_DDS_UI"], "DDS UI service", "svc-dds-ui@invalid"),
    user(admin, env["PW_ADMIN_USER"], "VHP test admin", env["ADMIN_EMAIL"], is_admin=True),
]

# role -> users (README "Casdoor" has the same table, with what each role is for)
role_members = {
    "vhp_service": ["svc-sftpreader", "svc-messaging-api", "svc-queuereader", "svc-dds-ui"],
    "vhp_messaging_post": ["svc-sftpreader"],
    "vhp_messaging_get": [],
    "vhp_im_client": ["svc-queuereader"],
    "vhp_ui_user": [admin],
    "vhp_ui_admin": [admin],
    "vhp_im_api": [admin],
    "vhp_im_management": [admin],
}
roles = [{"owner": ORG, "name": r, "displayName": r, "isEnabled": True, "roles": [],
          "users": [f"{ORG}/{u}" for u in members]} for r, members in role_members.items()]

json.dump({"organizations": [org], "applications": [app], "users": users, "roles": roles}, sys.stdout, indent=2)
