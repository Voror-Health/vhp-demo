# Running a set of sample files through the test system

This follows one EMIS extract for EMIS99 from the drop folder to the Compass database `demo_compass`, stage by
stage. Each stage says where to look, so the first one that goes wrong is where to dig. Run the commands on the
test host as root. `sudo ./tools/pipeline-status.sh` shows every stage at once.

```
drop folder ─► SFTP Reader ─► vhp-api PostMessageAsync ─► VhpInbound ─► inbound reader (EMIS → FHIR, ehr)
   ─► VhpProtocol ─► protocol reader (DPA + distribution projects from DataSteward)
   ─► VhpTransform ─► transform reader (FHIR → Compass rows) ─► VhpSubscriber ─► subscriber reader ─► demo_compass
```

## 0. Before you start

- `sudo -E ./install.sh --only verify` reports **All checks passed**. A failed check there will also stop the
  pipeline, so fix it first.
- Trust the test CA in your browser (`https://<host>/vhp-test-ca.crt`) or accept the warning.
- Optional: open the UIs as `vhp-admin` (password `PW_ADMIN_USER` in `/etc/vhp/secrets.env`):
  - DDS UI `https://<host>/vhp-dds-ui/`: exchanges, queues, the SFTP Reader feed.
  - DataSteward `https://<host>/vhp-datasteward/`: organisation EMIS99, its DPA and the distribution project `demo_compass`.
  - SFTP Reader status `https://<host>/vhp-sftpreader/EMIS99/`.
  - RabbitMQ `https://<host>/rabbitmq/`, as the demo user.

## 1. The sample files

**Populate mode** already has one: phase `testdata` extracts the EMIS 5.1 test extract
`test-data/emis5_1testdata.zip` (`.csv.gpg`, encrypted for demo3's PGP key, which Dev-Populate.sql's feed carries) into
that feed's drop folder `/opt/sftpreader/sftp/`, as the install's last step. (The 8.1 set is left as a zip in
`/opt/sftpreader/`: "The 8.1 test data" below.)
The phase restarts Tomcat so that the reader picks it up at once (it polls on start, then every 3600 seconds). Steps 1 to 3 below are then done; after a reset with `--clear-drop`, put the files back
with `sudo ./install.sh --only testdata`. Elsewhere in this guide, read `/opt/sftpreader/sftp/` for
`/var/vhp/drop/EMIS99/`, and the populate file's configuration and service names for `EMIS99`.

Use a **synthetic** EMIS extract (no real patient data). The SFTP Reader checks it the way it checks a real one:

- **File names:** `<processingId>_<Schema>_<Table>_<yyyyMMddHHmmss>_<SharingAgreementGuid>.csv`, for example
  `291_Agreements_SharingOrganisation_20150211164536_45E7CD20-EE37-41AB-90D6-DC9D4B03D102.csv`. Files may also be
  `.csv.gpg` (step 3).
- **One batch = one extract:** every file has the same processing id and the same extract date-time, and the batch
  holds **every file type** registered for the interface type (`sftpreader.interface_file_type`), no more and no
  fewer ("Could not find file of type ..." / "Incorrect number of files in batch").
- **One sharing agreement:** the GUID at the end of every name must equal `EMIS_SHARING_AGREEMENT_GUID`.
- **The organisation:** `Agreements_SharingOrganisation` must list the organisation as activated, and
  `Admin_Organisation` must give its **ODS code as EMIS99** (or whatever `EMIS_ODS_CODE` is). The splitter maps the
  EMIS organisation GUID to that ODS code (`emis_organisation_map`), and the messaging API looks the publisher service
  up by it. If you set `EMIS_ORG_GUID`, the install pre-loaded that mapping.

List the file types the reader expects:

```bash
mysql -e "SELECT t.interface_type_name, f.file_type_identifier FROM sftpreader.interface_file_type f
          JOIN sftpreader.interface_type t USING (interface_type_id)
          WHERE t.interface_type_name = '$(. ./test-system.env; echo "$EMIS_INTERFACE_TYPE_NAME")' ORDER BY 2"
```

## 2. Check the feed settings

```bash
mysql sftpreader -e "SELECT * FROM configuration_kvp; SELECT * FROM emis_organisation_map"
```

`SharingAgreementGuid` must be there. If you didn't know the GUID when installing, set it in `test-system.env`
and run `sudo -E ./install.sh --only seed` (or insert the row: see `phases/seed.sh` step 4).

## 3. Drop the files

```bash
sudo install -o tomcat -g vhp -m 0664 /path/to/extract/*.csv /var/vhp/drop/EMIS99/
```

To test decryption as well, encrypt them the way EMIS does first (signed by the sender test key, encrypted to this
system's key) and drop the `.gpg` files instead:

```bash
sudo ./tools/encrypt-sample.sh /path/to/extract/*.csv          # writes <file>.csv.gpg
sudo install -o tomcat -g vhp -m 0664 /path/to/extract/*.csv.gpg /var/vhp/drop/EMIS99/
```

The reader polls every 60 seconds (`configuration.poll_frequency_seconds`). Copy all of an extract's files in
before the next poll, or copy them to a folder alongside and `mv` them in, so the reader never sees half an extract.

## 4. Follow the batch

| # | Stage | Check | Expect |
|---|---|---|---|
| 1 | SFTP Reader picks the files up | status page, or `SELECT * FROM sftpreader.batch ORDER BY batch_id DESC LIMIT 1` | a batch for EMIS99, `is_complete` 1 |
| 2 | SFTP Reader splits and validates | `sftpreader.batch_split`; files under `/var/vhp/shared/EMIS99/` | one split per organisation |
| 3 | SFTP Reader notifies the messaging API | `SELECT was_success, error_text FROM sftpreader.notification_message ORDER BY 1 DESC LIMIT 3` | `was_success` 1 |
| 4 | Messaging API accepts it | `SELECT event_desc, COUNT(*) FROM audit.exchange_event GROUP BY 1` | `Receive`, `Validate` |
| 5 | Inbound queue reader | events `Transform_Start`, `Transform_End`; `SELECT COUNT(*) FROM ehr.resource_current` | FHIR resources for the service |
| 6 | Protocol queue reader | `journalctl -u vhp-queuereader@protocol -n 50` | the batch sent on to `VhpTransform` for `demo_compass` |
| 7 | Transform queue reader | events `Transform_Out_End`, `Posted_To_Subscriber_Queue`; `subscriber_transform_demo_compass.subscriber_id_map_3` | ID map rows |
| 8 | Subscriber queue reader | event `Send`; `SELECT COUNT(*) FROM demo_compass.patient` | rows in the Compass tables |

**Expected with the 5.1 test extract:** duplicate-key messages in the transform reader's log (`DeadlockHandler ...
Duplicate entry`). The data holds duplicates on purpose, to test that the transforms guard against them. They are
retried; what matters is that `error_xml` stays NULL in `audit.exchange_subscriber_transform_audit` and
`audit.exchange_subscriber_send_audit`. The extract also holds a second organisation (D82027) with no DPA, so its
notification fails with "no DPA exists". The first full run (2026-12-02) ended with 5,038 patients and 160,456
observations in `demo_compass`.

On RabbitMQ, each `Vhp*-All` queue should drain to 0, and every `Vhp*-DLQ` should stay empty. A message in a DLQ was
published with a routing key no queue is bound to.

```bash
sudo watch -n 10 ./tools/pipeline-status.sh
mysql -e "SELECT COUNT(*) FROM demo_compass.patient; SELECT COUNT(*) FROM demo_compass.observation"
```

## 5. When a stage fails

| Where | Look at | Common causes |
|---|---|---|
| 1-3 | `/opt/tomcat/logs/catalina.out` (SFTP Reader) | file names or file set wrong (step 1); `SharingAgreementGuid` missing or different; organisation not activated; `Failed to find organisation record for EMIS Org GUID` (no ODS mapping) |
| 3 | `notification_message.error_text` | 401/403: `svc-sftpreader` roles (`install.sh --only verify`); HTTP 415: wrong `api_url` |
| 4 | `catalina.out` (vhp-api), `audit.exchange_event` | `Failed to find or create system for service EMIS99 EMISCSV version 5.1`: `admin.service` / library item (phase `seed`), or the feed's software/version; `"addresses" is null`: the `rabbit` row (restart Tomcat after fixing it) |
| 5-8 | `journalctl -u vhp-queuereader@<queue>` | missing `reference` data (`read2_lookup`), `publisher_common` tables, a 401 from DataSteward or the IM; exit code 1024 means it gave up on an exchange and is not restarted: fix the cause, then `systemctl start vhp-queuereader@<queue>` |
| 6 | protocol log | `hasDPA` false or no distribution project: DataSteward rows (phase `seed` step 2, `install.sh --only verify`) |

The deployment guide's "Known failure signatures" table lists more.

## 6. Run it again

```bash
sudo ./tools/reset-pipeline.sh --dry-run      # optional: every table the run changed
sudo ./tools/reset-pipeline.sh --clear-drop   # back to the baseline, with an empty drop folder
```

The reset restores each changed table from the baseline the install took (README "Resetting the demo"), so it covers
every table a run writes, not only a list. Leave out `--clear-drop` to have the reader pick the same files up again.

## 7. The 8.1 test data

The install leaves a second EMIS set as `/opt/sftpreader/emis8_1testdata.zip` and does nothing with it. It holds nine
extracts (one bulk of 22 October 2026, then eight deltas to 4 November) of 21 files each. These steps switch the
populate-mode feed `test-emis` from the 5.1 set to this one. They replace the 5.1 run: both sets can't be in the drop
folder at once, because the reader lists it with its sub-folders and stops at the first file type or sharing agreement
its feed doesn't expect.

**You need**, from whoever supplied the data (the install doesn't have them):
- the private key the files are encrypted for, key id `608D5FC376DDEBF6`, and its passphrase. It is not the key of the
  5.1 set, so with the installed settings every file fails with "Unable to find secret key to decrypt the message";
- the sender's public key (EMIS's signing key).

**1. Go back to the baseline, with an empty drop folder.** Do this first: the reset also puts the feed's settings back
to 5.1, and the feed's interface type can't be changed once it has batches.

```bash
sudo ./tools/reset-pipeline.sh --clear-drop
sudo systemctl stop tomcat
```

**2. Feed settings.** A new interface type with the 21 file types of this set (the 5.1 type has 18), the sharing
agreement in its file names, and version 8.1 on both the feed and its system. The messaging API refuses the batch if
those two versions differ. (The transform itself works the version out from the files.)

```bash
sudo mysql <<'SQL'
START TRANSACTION;
INSERT INTO sftpreader.interface_type VALUES (2, 'EMIS-EXTRACT-SERVICE-8-1', 1);
INSERT INTO sftpreader.interface_file_type
    SELECT 2, file_type_identifier FROM sftpreader.interface_file_type WHERE interface_type_id = 1;
INSERT INTO sftpreader.interface_file_type VALUES
    (2, 'Admin_PatientHistory'), (2, 'Audit_PatientAudit'), (2, 'Audit_RegistrationAudit');
UPDATE sftpreader.configuration SET interface_type_id = 2, software_version = '8.1' WHERE configuration_id = 'test-emis';
UPDATE sftpreader.configuration_kvp SET value = '357E8A3D-276F-4CEA-90C9-BC38CA9ED648'
    WHERE configuration_id = 'test-emis' AND `key` = 'SharingAgreementGuid';
UPDATE admin.item SET xml_content = REPLACE(xml_content, '<messageFormatVersion>5.1<', '<messageFormatVersion>8.1<')
    WHERE id = '261a7662-a790-4ded-bea8-acb91bcc1620';
COMMIT;
SQL
sudo systemctl start tomcat
```

**3. Keys.** In the DDS UI (`https://<host>/vhp-dds-ui/`, as a `vhp_ui_admin` user) open the SFTP Reader page, edit the
feed `test-emis`, and replace the PGP sender public key, recipient public key, recipient private key and its password.
Leave **Hostname** blank: that is what makes the reader read `/opt/sftpreader/sftp` as a local folder. A feed with a
hostname tries a real SFTP server, and with no real client key it stops with JSch "invalid privatekey". (Before
2026-12-03 the DDS UI insisted on a hostname; if you set up a feed that way, edit it and clear the hostname, or blank
`hostname` in `sftpreader.configuration_sftp`.)
Then `sudo systemctl restart tomcat`: the reader only reads its settings when it starts.

**4. The practice.** See which organisation the set is for:

```bash
D=$(sudo -u tomcat mktemp -d /tmp/emis81.XXXXXX)
sudo -u tomcat unzip -q -j /opt/sftpreader/emis8_1testdata.zip '*bulk_*_Agreements_SharingOrganisation_*' '*bulk_*_Admin_Organisation_*' -d "$D"
for f in "$D"/*.gpg; do sudo /opt/sftpreader/run.sh EMIS DecryptGpg test-emis "$f" "${f%.gpg}"; done
sudo cat "$D"/*SharingOrganisation*.csv       # the OrganisationGuid with IsActivated true
sudo grep -i '<that OrganisationGuid>' "$D"/*Admin_Organisation_*.csv      # its ODSCode
```

If its ODS code isn't EMIS99, the rest of the pipeline needs to know the practice, as it does EMIS99:
- DDS UI, Services: a service with that ODS code, the same system (`EMIS`) and the publisher configuration `publisher_a`;
- DataSteward: the organisation with that ODS code, added as a publisher to the DPA and to the distribution project
  that EMIS99 is in. Without the DPA the reader logs "Skipping posting to Messaging API because no DPA exists for organisation '<ODS code>' ...", naming the organisation it looked up.

Restart the apps so they see it: `sudo systemctl restart tomcat 'vhp-queuereader@*'`.

**5. Unzip into the drop folder.** The files are unpacked beside it and moved in together, so the reader doesn't see
half an extract:

```bash
sudo -u tomcat mkdir /opt/sftpreader/emis81 && sudo -u tomcat unzip -q -j /opt/sftpreader/emis8_1testdata.zip -d /opt/sftpreader/emis81
sudo -u tomcat sh -c 'mv /opt/sftpreader/emis81/*.gpg /opt/sftpreader/sftp/ && rmdir /opt/sftpreader/emis81'
sudo systemctl restart tomcat      # polls at once; otherwise on the next poll, up to an hour later
```

Follow it as in step 4 of this guide; `sftpreader.batch` should end with nine complete batches. If the reader stops,
`sftpreader.configuration_polling_attempt.exception_text` says why.

**Back to 5.1:** `sudo ./tools/reset-pipeline.sh --clear-drop`, then `sudo ./install.sh --only testdata`. The reset puts back the feed, key and system settings. It leaves DataSteward alone (`--include-config` puts that back too).

**Not verified (2026-12-02):** steps 3 to 5, since the key isn't available here. Step 1 was run, and step 2's SQL was
tried after it and rolled back.
