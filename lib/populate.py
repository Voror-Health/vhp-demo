#!/usr/bin/env python3
"""Helpers for populate mode (POPULATE_SQL, README "Populate mode"): the install loads a Dev-Populate.sql-style file
instead of writing its own config rows and seed, and builds what those rows expect.

  populate.py render [--again] <file.sql>
                                  the file as loaded: DEMO_HOST_MAP applied, CRs at line ends removed, and the
                                  config.config INSERT made a REPLACE (so it can be loaded over existing rows);
                                  --again also makes every other INSERT an INSERT IGNORE (loading a changed file)
  populate.py strip <file.sql>    the file with its passwords and Casdoor client ids/secrets replaced by placeholders
                                  (__VHP_DEMO_PASSWORD__, __VHP_CLIENT_ID_<app-name>__, __VHP_CLIENT_SECRET_<app-name>__),
                                  which rotate swaps like any other value. For build-bundle.sh
  populate.py rotate              reads the config rows (as for plan) and prints SQL that swaps the file's passwords
                                  and Casdoor client ids/secrets for this box's (DEMO_PASSWORD, DEMO_CLIENT_SEED)
  populate.py plan                reads `mysql -N -B` output of "SELECT app_id, config_id, config_data FROM config"
                                  on stdin and prints, as JSON, what the rows need: MySQL and RabbitMQ users, queue
                                  readers and their queues, folders, the IM context, the token checks for verify,
                                  and the Casdoor applications and users the rows name

Standard library only. DEMO_HOST_MAP is "old=new old2=new2", applied in order (also used by casdoor_from_export.py).
"""
import hashlib
import hmac
import json
import os
import re
import sys
import urllib.parse


def host_map():
    pairs = []
    for pair in os.environ.get("DEMO_HOST_MAP", "").split():
        old, sep, new = pair.partition("=")
        if not sep or not old:
            sys.exit(f"populate: DEMO_HOST_MAP entry {pair!r} is not old=new")
        pairs.append((old, new))
    return pairs


def render(path, again=False):
    text = open(path, encoding="utf-8", errors="surrogateescape").read()
    text = text.replace("\r\n", "\n")
    for old, new in host_map():
        text = text.replace(old, new)
    text = re.sub(r"^INSERT\s+INTO\s+`?config`?\.`?config`?\s", "REPLACE INTO `config`.`config` ", text,
                  flags=re.I | re.M)
    if again:
        # Loading a changed file over the first load: rows already there are kept (config rows are replaced).
        text = re.sub(r"^INSERT\s+INTO\s", "INSERT IGNORE INTO ", text, flags=re.I | re.M)
    sys.stdout.write(text)


def strip(path):
    """Prints the file with a placeholder for every password, client id and client secret. Each application's pair gets
    its own placeholders, because rotate gives each application its own id and secret."""
    text = open(path, encoding="utf-8", errors="surrogateescape", newline="").read()
    plain = text.replace('\\"', '"')   # the JSON is in SQL strings, with or without escaped quotes
    holders = {}

    def hold(old, new):
        if len(old) < 8:
            sys.exit(f"populate strip: a value for {new} is under 8 characters, too short to replace safely")
        if holders.setdefault(old, new) != new:
            sys.exit(f"populate strip: one value is used for both {holders[old]} and {new}")

    field = lambda obj, name: (re.search(rf'"{name}"\s*:\s*"([^"]+)"', obj) or [None, None])[1]
    for old in re.findall(r'"password"\s*:\s*"([^"]+)"', plain):
        hold(old, "__VHP_DEMO_PASSWORD__")
    # Up to the next brace, which may open a nested object (information-model's gateway).
    for obj in re.findall(r'\{[^{}]*"client-(?:id|secret)"[^{}]*', plain):
        app = field(obj, "app-name")
        if not app:
            sys.exit("populate strip: a row with a client id has no app-name")
        for name, label in (("client-id", "ID"), ("client-secret", "SECRET")):
            if field(obj, name):
                hold(field(obj, name), f"__VHP_CLIENT_{label}_{app}__")
    for old, new in holders.items():
        text = text.replace(old, new)
    left = [v for v in re.findall(r'"(?:password|client-id|client-secret)"\s*:\s*"([^"]+)"', text.replace('\\"', '"'))
            if not re.fullmatch(r"__VHP_[A-Za-z0-9_.-]+__", v)]
    if left:
        sys.exit(f"populate strip: {len(left)} value(s) were not replaced")
    sys.stdout.reconfigure(encoding="utf-8", errors="surrogateescape", newline="")
    sys.stdout.write(text)
    print(f"stripped {len(holders)} value(s)", file=sys.stderr)


def unescape_batch(s):
    # mysql -B escapes \, newline, tab and NUL in values
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            out.append({"n": "\n", "t": "\t", "0": "\0", "\\": "\\"}.get(n, n))
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def walk(node):
    """Yields every dict inside a JSON value."""
    if isinstance(node, dict):
        yield node
        for v in node.values():
            yield from walk(v)
    elif isinstance(node, list):
        for v in node:
            yield from walk(v)


def read_rows():
    """Config rows from `mysql -N -B` on stdin: ({(app_id, config_id): text}, {key: parsed JSON}, [problems])."""
    rows, parsed, problems = {}, {}, []
    # Only \n ends a row: mysql -B escapes newlines in values but not carriage returns (some rows have them).
    for line in sys.stdin.read().split("\n"):
        if not line:
            continue
        app_id, config_id, data = (unescape_batch(p) for p in line.split("\t", 2))
        rows[(app_id, config_id)] = data
    for key, data in rows.items():
        if data.lstrip().startswith(("{", "[")):
            try:
                parsed[key] = json.loads(data)
            except ValueError as e:
                problems.append(f"config row {key[0]}/{key[1]} is not valid JSON ({e}); the apps can't read it either")
    return rows, parsed, problems


def sql_str(s):
    return "'" + s.replace("\\", "\\\\").replace("'", "''") + "'"


def client_creds(seed, app_name):
    """This box's client id (20 hex) and secret (40 hex) for a Casdoor application: derived from the box's seed, so
    every run gives the same pair and every box a different one."""
    mac = lambda what: hmac.new(seed.encode(), f"{what}:{app_name}".encode(), hashlib.sha256).hexdigest()
    return mac("client-id")[:20], mac("client-secret")[:40]


def rotate():
    """Prints SQL that replaces the file's secrets in config.config with this box's: every "password" value becomes
    DEMO_PASSWORD, and each auth row's client-id / client-secret becomes the box's pair for its app-name. Values are
    replaced as whole JSON strings ("..."), wherever they occur in the rows."""
    password, seed = os.environ.get("DEMO_PASSWORD", ""), os.environ.get("DEMO_CLIENT_SEED", "")
    if len(password) < 8 or len(seed) < 16:
        sys.exit("populate rotate: DEMO_PASSWORD (8+ characters) and DEMO_CLIENT_SEED must be set")
    rows, parsed, problems = read_rows()
    mapping, skipped = {}, set()
    for value in parsed.values():
        for obj in walk(value):
            pw = obj.get("password")
            if isinstance(pw, str) and pw != password:
                # A short value could also be ordinary text in some row; those are left alone and reported.
                if len(pw) >= 8:
                    mapping[pw] = password
                else:
                    skipped.add(pw)
    apps = {}
    for (app_id, config_id), value in parsed.items():
        if config_id == "auth" and isinstance(value, dict) and value.get("app-name"):
            new_id, new_secret = client_creds(seed, value["app-name"])
            for old, new in ((value.get("client-id"), new_id), (value.get("client-secret"), new_secret)):
                if isinstance(old, str) and len(old) >= 8 and old != new:
                    if mapping.get(old, new) != new:
                        sys.exit(f"populate rotate: {old[:6]}... is used for two different things; can't rotate it")
                    mapping[old] = new
            apps[value["app-name"]] = True
    for old, new in mapping.items():
        q_old, q_new = json.dumps(old), json.dumps(new)
        print(f"UPDATE config SET config_data = REPLACE(config_data, {sql_str(q_old)}, {sql_str(q_new)}) "
              f"WHERE INSTR(config_data, {sql_str(q_old)}) > 0;")
    print(f"rotated {len(mapping)} value(s): the passwords and {len(apps)} application(s)' client ids and secrets",
          file=sys.stderr)
    if skipped:
        print(f"left as they are (under 8 characters): {len(skipped)} password value(s)", file=sys.stderr)


def plan():
    rows, parsed, problems = read_rows()

    def conflict(kind, name, a, b, where):
        problems.append(f"{kind} user {name} has two different passwords (in {where[0]} and {where[1]}); "
                        f"one user can only have one: make the rows agree")

    # MySQL: every {url: jdbc:mysql://host/db, username, password}.
    mysql, mysql_seen = {}, {}
    for key, value in parsed.items():
        for obj in walk(value):
            url, user, pw = obj.get("url"), obj.get("username"), obj.get("password")
            if not (isinstance(url, str) and url.startswith("jdbc:mysql://") and user and isinstance(pw, str)):
                continue
            u = urllib.parse.urlparse(url[len("jdbc:"):])
            db = u.path.lstrip("/").split("/")[0]
            where = f"{key[0]}/{key[1]}"
            if user in mysql_seen and mysql_seen[user][0] != pw:
                conflict("MySQL", user, mysql_seen[user][0], pw, (mysql_seen[user][1], where))
                continue
            mysql_seen.setdefault(user, (pw, where))
            mysql.setdefault(user, {"user": user, "password": pw, "hosts": set(), "databases": set()})
            mysql[user]["hosts"].add(u.hostname or "")
            if db:
                mysql[user]["databases"].add(db)

    # RabbitMQ: every row called rabbit.
    rabbit, rabbit_seen = {}, {}
    for (app_id, config_id), value in parsed.items():
        if config_id != "rabbit" or not isinstance(value, dict):
            continue
        user, pw, where = value.get("username"), value.get("password"), f"{app_id}/{config_id}"
        if not user:
            continue
        if user in rabbit_seen and rabbit_seen[user][0] != pw:
            conflict("RabbitMQ", user, rabbit_seen[user][0], pw, (rabbit_seen[user][1], where))
            continue
        rabbit_seen.setdefault(user, (pw, where))
        rabbit[user] = {"user": user, "password": pw, "nodes": value.get("nodes", ""),
                        "ssl": bool(value.get("ssl"))}

    # Queue readers: queuereader rows holding a QueueReaderConfiguration; their queue and the exchanges they post to.
    readers, exchanges = [], set()
    for (app_id, config_id), data in rows.items():
        if app_id == "queuereader" and "<QueueReaderConfiguration" in data:
            q = re.search(r"<Queue>\s*([^<\s]+)\s*</Queue>", data)
            readers.append({"config_id": config_id, "queue": q.group(1) if q else None})
        exchanges.update(re.findall(r"<Exchange>\s*([^<\s]+)\s*</Exchange>", data))
    queues = []
    for r in readers:
        if r["queue"] and "-" in r["queue"]:
            x, key = r["queue"].rsplit("-", 1)
            queues.append({"queue": r["queue"], "exchange": x, "routing_key": key})
            exchanges.add(x)
        else:
            problems.append(f"queue reader {r['config_id']}: queue {r['queue']!r} is not <exchange>-<routing key>")

    def get(app_id, config_id, *path):
        v = parsed.get((app_id, config_id))
        for p in path:
            v = v.get(p) if isinstance(v, dict) else None
        return v

    folders = {}
    for label, v in [("sftpreader storage temp_directory", get("sftpreader", "storage", "temp_directory")),
                     ("sftpreader storage shared_storage_path", get("sftpreader", "storage", "shared_storage_path")),
                     ("queuereader common_config shared_storage_path",
                      get("queuereader", "common_config", "shared_storage_path"))]:
        if isinstance(v, str) and v.startswith("/"):
            folders[v.rstrip("/")] = label
    kill_dir = get("queuereader", "common_config", "kill_file_location")

    # The IM webapp's context: the path of the URL the queue readers call.
    im_url = rows.get(("queuereader", "api")) or get("queuereader", "im", "url") or ""
    im_url = im_url.strip().strip('"')
    im_context = urllib.parse.urlparse(im_url).path.strip("/") or "vhp-information-model"

    # Token checks: each app's service user (its datasteward row) through its own application (its auth row),
    # as the apps do (ServiceAuthConfig), plus users named in auth rows themselves.
    tokens = []
    for (app_id, config_id), value in parsed.items():
        auth = parsed.get((app_id, "auth"))
        if not isinstance(auth, dict) or not isinstance(value, dict):
            continue
        if config_id in ("datasteward", "auth") and value.get("username") and value.get("password"):
            tokens.append({"app_id": app_id, "row": config_id, "app": auth.get("app-name"),
                           "client_id": auth.get("client-id"), "client_secret": auth.get("client-secret"),
                           "user": value["username"], "password": value["password"]})

    subscribers = sorted(c for (a, c) in rows if a == "db_subscriber")

    # Casdoor: one application per distinct auth row app-name, and every user the rows sign in as (service users in
    # datasteward/auth rows, the IM client's api-internal user).
    apps = {}
    for (app_id, config_id), value in parsed.items():
        if config_id == "auth" and isinstance(value, dict) and value.get("app-name"):
            a = apps.setdefault(value["app-name"], {"name": value["app-name"], "client_id": value.get("client-id"),
                                                    "client_secret": value.get("client-secret"), "app_ids": []})
            a["app_ids"].append(app_id)
            if a["client_id"] != value.get("client-id") or a["client_secret"] != value.get("client-secret"):
                problems.append(f"Casdoor application {value['app-name']} has different client ids/secrets in "
                                f"the auth rows of {', '.join(a['app_ids'])}")
    casdoor_users = sorted({t["user"] for t in tokens}
                           | {v.get("username") for (a, c), v in parsed.items()
                              if c == "api-internal" and isinstance(v, dict) and v.get("username")})
    out = {
        "mysql": [dict(v, hosts=sorted(v["hosts"]), databases=sorted(v["databases"])) for v in mysql.values()],
        "rabbit": list(rabbit.values()),
        "readers": readers, "queues": queues, "exchanges": sorted(exchanges),
        "folders": [{"path": p, "from": f} for p, f in sorted(folders.items())],
        "kill_dir": kill_dir, "im_context": im_context, "tokens": tokens, "subscribers": subscribers,
        "apps": list(apps.values()), "casdoor_users": casdoor_users,
        "problems": problems,
    }
    json.dump(out, sys.stdout, indent=2)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "render":
        render(sys.argv[2])
    elif len(sys.argv) == 4 and sys.argv[1] == "render" and sys.argv[2] == "--again":
        render(sys.argv[3], again=True)
    elif len(sys.argv) == 3 and sys.argv[1] == "strip":
        strip(sys.argv[2])
    elif len(sys.argv) == 2 and sys.argv[1] == "plan":
        plan()
    elif len(sys.argv) == 2 and sys.argv[1] == "rotate":
        rotate()
    else:
        sys.exit(__doc__)
