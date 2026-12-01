# The test organisation: the EMIS99 publisher service (admin), its DPA and distribution project (DataSteward), and
# its SFTP Reader feed reading a local drop folder. Values match Dev-Reset.sql and the deployment guide.
# Every insert is INSERT IGNORE with fixed ids, so a re-run changes nothing that is already there.
# shellcheck shell=bash

if [ -n "${POPULATE_SQL:-}" ]; then
    log "Populate mode: the service, DataSteward rows and SFTP Reader feed came from $(basename "$POPULATE_SQL")"
    return 0
fi

ODS=$EMIS_ODS_CODE
SERVICE_ID=2ab4cbc5-3833-4deb-bf97-a3108f7e26bb
SYSTEM_ID=a682668e-0ba8-41ed-8b33-4a7ca88fb14c
TECH_IF_ID=c7b2b71a-8761-477b-ba33-b9dfcdade203
DS_ORG=6f1c5b2e-0000-4000-8000-0000000000e1
DS_DPA=6f1c5b2e-0000-4000-8000-0000000000e2
DS_PROJECT=6f1c5b2e-0000-4000-8000-0000000000e3
DROP_DIR=$VHP_VAR/drop/$ODS

# --- 1. publisher service and system (admin). OpenEnvelope looks them up by ODS code and by format + version. ---
log "admin: service $ODS ($SERVICE_ID), system EMISCSV 5.1"
cols=$(mysql_value "SELECT COUNT(*) FROM information_schema.columns WHERE table_schema='admin' AND table_name='service'")
case "$cols" in
    13) svc_tail="NULL, 'publisher_a', NULL, NULL, NULL, NULL, NULL, 'test-emis', NULL" ;;
    12) svc_tail="NULL, 'publisher_a', NULL, NULL, NULL, NULL, 'test-emis', NULL" ;;
    *)  die "admin.service has $cols columns; the seed knows the 12- and 13-column forms (Dev-Reset.sql)" ;;
esac
mysql_db admin <<EOF
INSERT IGNORE INTO service VALUES ('$SERVICE_ID', 'test-emis', '$ODS',
  '[{"systemUuid":"$SYSTEM_ID","technicalInterfaceUuid":"$TECH_IF_ID","endpoint":"Publisher_Normal"}]', $svc_tail);
INSERT IGNORE INTO item VALUES ('$SYSTEM_ID', 'db9747b9-1f49-41d2-bc96-a3b5168d9d59',
  '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><libraryItem><uuid>$SYSTEM_ID</uuid><name>test-emis</name><description></description><folderUuid></folderUuid><system><uuid>$SYSTEM_ID</uuid><name>test-emis</name><technicalInterface><uuid>$TECH_IF_ID</uuid><name>test-emis</name><frequency>Daily</frequency><messageType>Patient Record</messageType><messageFormat>EMISCSV</messageFormat><messageFormatVersion>5.1</messageFormatVersion></technicalInterface></system></libraryItem>',
  'test-emis', NULL, '0');
INSERT IGNORE INTO active_item VALUES ('$SYSTEM_ID', 'db9747b9-1f49-41d2-bc96-a3b5168d9d59', '9', '0', 'b6ff900d-8fcd-43d8-af37-5db3a87a6ef6');
EOF

# --- 2. DataSteward: organisation, an active DPA, an authorised distribution project for demo_compass. ----------------
# master_mapping: child = organisation as PUBLISHER (8); parent = DPA (5) or PROJECT (14). Project type 4 =
# Distribution, status 0 = Active (vhp-datasteward README "Machine API").
log "datasteward: organisation $ODS, DPA, distribution project demo_compass"
mysql_db datasteward <<EOF || die "seeding DataSteward failed: compare the columns with the supplied base schema"
INSERT IGNORE INTO organisation (uuid, name, ods_code, is_service, type, active)
    VALUES ('$DS_ORG', 'test-emis', '$ODS', 0, 0, 1);
INSERT IGNORE INTO data_processing_agreement (uuid, name, description, dsa_status_id, start_date, end_date)
    VALUES ('$DS_DPA', '$ODS test DPA', 'VHP test system', 0, DATE_SUB(CURDATE(), INTERVAL 1 YEAR), NULL);
INSERT IGNORE INTO project (uuid, name, summary, project_type_id, project_status_id, security_architecture_id,
                            storage_protocol_id, start_date, end_date, config_name, authorised_by, authorised_date)
    VALUES ('$DS_PROJECT', 'demo_compass distribution', 'VHP test system: $ODS to demo_compass', 4, 0, 0, 0,
            DATE_SUB(CURDATE(), INTERVAL 1 YEAR), NULL, 'demo_compass', '$ADMIN_USER', NOW());
INSERT IGNORE INTO master_mapping (child_uuid, child_map_type_id, parent_uuid, parent_map_type_id, is_default)
    VALUES ('$DS_ORG', 8, '$DS_DPA', 5, 0), ('$DS_ORG', 8, '$DS_PROJECT', 14, 0);
EOF

# --- 3. PGP keys for the feed. EMIS sends .gpg files signed by EMIS and encrypted to us; plain .csv files skip the
# decrypt step, so the sample run works without them. tools/encrypt-sample.sh uses these keys to make .gpg files.
PGP=$VHP_ETC/pgp
if [ ! -f "$PGP/recipient-private.asc" ]; then
    log "Generating test PGP keys (recipient = this system, sender = a stand-in for EMIS)"
    install -d -m 0700 "$PGP" "$PGP/home"
    export GNUPGHOME=$PGP/home
    # The passphrase goes in on fd 0, never on the command line.
    gpgp() { printf '%s' "$PW_PGP" | gpg --batch --pinentry-mode loopback --passphrase-fd 0 "$@"; }
    gpgp --quick-gen-key "VHP test recipient <recipient@$VHP_HOSTNAME>" rsa3072 sign never
    gpgp --quick-add-key \
        "$(gpg --batch --with-colons --list-keys recipient@"$VHP_HOSTNAME" | awk -F: '/^fpr/ {print $10; exit}')" rsa3072 encr never
    gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "VHP test sender <sender@$VHP_HOSTNAME>" rsa3072 sign never
    gpg --batch --armor --export recipient@"$VHP_HOSTNAME" > "$PGP/recipient-public.asc"
    gpgp --armor --export-secret-keys recipient@"$VHP_HOSTNAME" > "$PGP/recipient-private.asc"
    gpg --batch --armor --export sender@"$VHP_HOSTNAME" > "$PGP/sender-public.asc"
    unset GNUPGHOME
    chmod 0600 "$PGP"/*.asc
fi

# --- 4. SFTP Reader: instance, configuration, local "SFTP" folder, PGP, sharing agreement, organisation map. --------
log "sftpreader: instance and configuration $ODS reading $DROP_DIR"
if_id=$(mysql_value "SELECT interface_type_id FROM sftpreader.interface_type WHERE interface_type_name='$EMIS_INTERFACE_TYPE_NAME'")
if [ -z "$if_id" ]; then
    mysql_root -N -B -e "SELECT CONCAT('  ', interface_type_id, '  ', interface_type_name) FROM sftpreader.interface_type ORDER BY 1" >&2
    die "no interface_type named $EMIS_INTERFACE_TYPE_NAME (set EMIS_INTERFACE_TYPE_NAME to one of the names above)"
fi
sql_q() { python3 -c 'import sys; print("\x27" + sys.stdin.read().replace("\\", "\\\\").replace("\x27", "\x27\x27") + "\x27")'; }
mysql_db sftpreader <<EOF
INSERT IGNORE INTO instance (instance_name) VALUES ('$ODS');
INSERT IGNORE INTO configuration (configuration_id, interface_type_id, poll_frequency_seconds, local_root_path,
                                  configuration_friendly_name, software_content_type, software_version)
    VALUES ('$ODS', $if_id, 60, '$ODS', '$ODS test practice', 'EMISCSV', '5.1');
INSERT IGNORE INTO instance_configuration (instance_name, configuration_id) VALUES ('$ODS', '$ODS');
-- A blank hostname makes the reader list remote_path as a local folder (sources/ConnectionActivator).
INSERT IGNORE INTO configuration_sftp (configuration_id, hostname, port, remote_path, username,
                                       client_public_key, client_private_key, client_private_key_password, host_public_key)
    VALUES ('$ODS', '', 0, '$DROP_DIR', '', '', '', '', '');
INSERT IGNORE INTO configuration_pgp (configuration_id, file_extension_filter, sender_public_key,
                                      recipient_public_key, recipient_private_key, recipient_private_key_password)
    VALUES ('$ODS', '.gpg', $(sql_q < "$PGP/sender-public.asc"), $(sql_q < "$PGP/recipient-public.asc"),
            $(sql_q < "$PGP/recipient-private.asc"), '$PW_PGP');
EOF
if [ -n "${EMIS_SHARING_AGREEMENT_GUID:-}" ]; then
    mysql_db sftpreader -e "INSERT INTO configuration_kvp (configuration_id, \`key\`, value) VALUES ('$ODS', 'SharingAgreementGuid', '$EMIS_SHARING_AGREEMENT_GUID') ON DUPLICATE KEY UPDATE value = VALUES(value)"
else
    warn "EMIS_SHARING_AGREEMENT_GUID is blank: set it before the first batch (SAMPLE-RUN.md step 2)"
fi
if [ -n "${EMIS_ORG_GUID:-}" ]; then
    mysql_db sftpreader -e "INSERT INTO emis_organisation_map (guid, name, ods_code) VALUES ('$EMIS_ORG_GUID', 'test-emis', '$ODS') ON DUPLICATE KEY UPDATE ods_code = VALUES(ods_code)"
fi
install -d -m 2775 -o tomcat -g vhp "$DROP_DIR"
