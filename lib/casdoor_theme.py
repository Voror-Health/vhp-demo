#!/usr/bin/env python3
"""Writes the SQL that gives Casdoor's sign-in page the VHP look (README "Casdoor sign-in page"), to stdout.

  python3 lib/casdoor_theme.py <brand url>      e.g. https://vhp.example:8443/vhp-brand

Every application outside the built-in organisation gets the stylesheet, side panel and footer from
templates/casdoor-brand/, the navy/white logos and the theme colour; every organisation outside built-in gets the logos,
favicon and theme. It is SQL rather than init_data.json because Casdoor runs with initDataNewOnly, which never updates an
existing application, and because the populate modes make their applications elsewhere. Casdoor's admin console
(organisation built-in, app-built-in) keeps its own look. The logo and favicon columns are varchar(200), so the images
are files that nginx serves under /vhp-brand/ on Casdoor's port (casdoor_theme in lib/common.sh installs them).
"""
import json
import os
import sys

if len(sys.argv) != 2 or not sys.argv[1].startswith("https://"):
    sys.exit("usage: casdoor_theme.py https://<host>:<port>/vhp-brand")
brand = sys.argv[1].rstrip("/")
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "templates", "casdoor-brand")


def template(name):
    return open(os.path.join(here, name), encoding="utf-8").read().replace("{{BRAND_URL}}", brand).strip()


def q(value):
    """A MySQL string literal (default sql_mode: backslash escapes on)."""
    return "'" + str(value).replace("\\", "\\\\").replace("'", "''").replace("\n", "\\n") + "'"


theme = json.dumps({"themeType": "default", "colorPrimary": "#04466b", "borderRadius": 6,
                    "isCompact": False, "isEnabled": True})
# Password only: the box has no email/SMS provider for "Verification code", and Casdoor v4.26 shows a tab for every
# listed method (WebAuthn and Face ID too, even with rule "None").
signin_methods = json.dumps([{"name": "Password", "displayName": "Password", "rule": "All"}])
css = template("form.css")
logo, logo_dark, favicon = (f"{brand}/{f}" for f in ("vhp-logo-navy.png", "vhp-logo-white.png", "favicon.png"))
for url in (logo, logo_dark, favicon):
    if len(url) > 200:
        sys.exit(f"casdoor_theme.py: {url} is longer than Casdoor's 200-character logo/favicon columns")

print("SET NAMES utf8mb4;")
print("UPDATE application SET "
      f"title = 'Voror Health Platform', logo = {q(logo)}, logo_dark = {q(logo_dark)}, favicon = {q(favicon)}, "
      f"form_css = {q(css)}, form_css_mobile = {q(css)}, form_offset = 4, form_side_html = {q(template('side.html'))}, "
      f"footer_html = {q(template('footer.html'))}, theme_data = {q(theme)}, signin_methods = {q(signin_methods)} "
      "WHERE organization <> 'built-in';")
print("UPDATE organization SET "
      f"logo = {q(logo)}, logo_dark = {q(logo_dark)}, favicon = {q(favicon)}, theme_data = {q(theme)} "
      "WHERE name <> 'built-in';")
