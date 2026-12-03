#!/usr/bin/env python3
"""Prints the SQL that writes every config row the test system needs (config.config), as
INSERT ... ON DUPLICATE KEY UPDATE, so a re-run rewrites them. Rows and shapes follow the deployment guide
(docs/Voror Health Platform Deployment Guide.docx) and each app's README "Configuration" section.

Settings come from the environment (install.sh exports test-system.env and /etc/vhp/secrets.env).
"""
import json
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
env = os.environ
app_url = env["APP_URL"]
casdoor = env["CASDOOR_URL"]
shared = "/var/vhp/shared"
DS_URL = app_url + "/vhp-datasteward/machine-api"
JDBC_OPTS = "useSSL=false&allowPublicKeyRetrieval=true&serverTimezone=UTC"


def jdbc(db):
    return f"jdbc:mysql://127.0.0.1:3306/{db}?{JDBC_OPTS}"


def core_db(db):
    # allowLoadLocalInfile: the EMIS imports and the subscriber filer use LOAD DATA LOCAL INFILE
    return {"url": jdbc(db) + "&allowLoadLocalInfile=true", "username": "vhp_core", "password": env["PW_MYSQL_CORE"]}


def template(name):
    with open(os.path.join(here, "..", "templates", name), encoding="utf-8") as f:
        return f.read().replace("{{SHARED_STORAGE}}", shared)


# One Casdoor application for every webapp (see lib/casdoor_init.py).
auth = {"casdoor-endpoint": casdoor, "org-name": "voror", "app-name": "vhp",
        "client-id": env["CASDOOR_CLIENT_ID"], "client-secret": env["PW_CASDOOR_CLIENT_SECRET"]}


def datasteward(user, pw_var):
    return {"url": DS_URL, "username": user, "password": env[pw_var], "cache-seconds": 300, "timeout-seconds": 30}


rows = []


def row(app_id, config_id, data):
    rows.append((app_id, config_id, data if isinstance(data, str) else json.dumps(data, indent=2)))


# --- global: RabbitMQ, routing keys, Endeavour databases, the subscriber ---------------------------------------
row("global", "rabbit", {"nodes": "127.0.0.1:5672", "username": "vhp", "password": env["PW_RABBIT"],
                         "managementPort": 15672, "managementProtocol": "http"})
row("global", "routings", [
    {"uuid": f"5b0c9a3e-0000-4000-8000-00000000000{i}", "exchangeName": x, "regex": ".*", "routeKey": "All",
     "name": "All", "description": "test: everything"}
    for i, x in enumerate(["VhpInbound", "VhpProtocol", "VhpTransform", "VhpSubscriber"], start=1)])
for cid, db in [("db_admin", "admin"), ("db_audit", "audit"), ("db_eds", "eds"), ("db_reference", "reference"),
                ("db_publisher_common", "publisher_common"),
                ("db_ehr:publisher_a", "ehr"), ("db_publisher_transform:publisher_a", "publisher_transform"),
                ("db_subscriber_transform:demo_compass", "subscriber_transform_demo_compass"),
                ("db_subscriber:demo_compass", "demo_compass")]:
    row("global", cid, core_db(db))
row("global", "db_information_model",
    {"url": jdbc("information_model"), "username": "vhp_im", "password": env["PW_MYSQL_IM"]})
row("db_subscriber", "demo_compass", {"subscriber_type": "compass_v2", "cohort_type": "all_patients",
                                      "subscriber_location": "internal", "pseudonymised": False,
                                      "description": "Test Compass for " + env["EMIS_ODS_CODE"]})

# --- DataSteward ----------------------------------------------------------------------------------------------
row("datasteward", "auth", auth)
row("datasteward", "database", {"url": jdbc("datasteward"), "username": "vhp_datasteward_app",
                                "password": env["PW_MYSQL_DATASTEWARD"], "pool": {"min-idle": 2, "max-pool-size": 20}})

# --- messaging API (vhp-api) --------------------------------------------------------------------------------------
row("messaging-api", "auth", auth)
row("messaging-api", "datasteward", datasteward("svc-messaging-api", "PW_SVC_MESSAGING_API"))
row("messaging-api", "api-configuration", template("messaging-api-configuration.xml"))

# --- SFTP Reader --------------------------------------------------------------------------------------------------
row("sftpreader", "auth", auth)
row("sftpreader", "datasteward", datasteward("svc-sftpreader", "PW_SVC_SFTPREADER"))
row("sftpreader", "api", {"api_url": app_url + "/vhp-api/api/PostMessageAsync"})
row("sftpreader", "storage", {"temp_directory": "/var/vhp/sftpreader/tmp", "shared_storage_path": shared})
row("sftpreader", "database", {"url": jdbc("sftpreader"), "username": "vhp_sftpreader",
                               "password": env["PW_MYSQL_SFTPREADER"], "pool": {"min-idle": 1, "max-pool-size": 3}})

# --- queue readers --------------------------------------------------------------------------------------------------
row("queuereader", "auth", auth)
row("queuereader", "datasteward", datasteward("svc-queuereader", "PW_SVC_QUEUEREADER"))
# TransformConfig reads the shared storage path here (the pipeline XML has no place for it any more).
# kill_file_location: where kill.sh / restart.sh in /opt/queuereader write and the readers leave their .exit files
# (demo3 and Dev-Populate.sql use the same folder).
row("queuereader", "common_config", {"shared_storage_path": shared, "kill_file_location": "/opt/queuereader/kill"})
row("queuereader", "api", app_url + "/vhp-information-model")      # IMClient's base URL: a plain string
for q in ("inbound", "protocol", "transform", "subscriber"):
    row("queuereader", q, template(f"queuereader-{q}.xml"))

# --- DDS UI ---------------------------------------------------------------------------------------------------------
row("dds-ui", "auth", auth)
row("dds-ui", "datasteward", datasteward("svc-dds-ui", "PW_SVC_DDS_UI"))

# --- Information Model ------------------------------------------------------------------------------------------
row("information-model", "auth", auth)
row("information-model", "database", {"url": jdbc("information_model"), "username": "vhp_im",
                                      "password": env["PW_MYSQL_IM"], "class": "com.mysql.cj.jdbc.Driver"})


def sql_str(s):
    return "'" + s.replace("\\", "\\\\").replace("'", "''") + "'"


out = sys.stdout
out.write("-- generated by vhp-demo/lib/config_rows.py\n")
for app_id, config_id, data in rows:
    out.write(f"INSERT INTO config (app_id, config_id, config_data) VALUES ({sql_str(app_id)}, {sql_str(config_id)}, "
              f"{sql_str(data)}) ON DUPLICATE KEY UPDATE config_data = VALUES(config_data);\n")
