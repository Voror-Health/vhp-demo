# Test-system deploy script: prerequisites and open items

Working notes for the planned one-shot deploy script that stands up a VHP test system
(Java 21, Tomcat 11, Casdoor, MySQL 8.4, RabbitMQ, plus vhp-sftpreader, vhp-messaging-api,
vhp-queuereader, vhp-information-model, vhp-dds-ui and vhp-datasteward) and runs a set of
sample EMIS files through the pipeline. Started 2026-11-25.

## Decided

- **RabbitMQ is in scope.** It was missing from the first component list. The script declares the
  `Vhp*` exchanges, their `-DLE` alternate exchanges, the `-DLQ` and `-All` queues and the bindings, as the
  deployment guide does by hand.
- **No SFTP server.** The SFTP Reader reads a local folder when `configuration_sftp.hostname` is
  empty (`sources/ConnectionActivator`: a blank hostname gives a `FileConnection`, which lists
  `remote_path` as a local or shared-storage path). The script creates a drop folder and points
  `remote_path` at it. The `configuration_pgp` row still applies to EMIS batches (see open item 6).
- **The user (Sophie) supplies the schemas and dumps** listed below, later.
- **Target (2026-11-26):** native install on **Ubuntu 24.04** (no Docker), reached by a **DNS name with a self-signed
  TLS** certificate (a local test CA), installing from **GitHub releases only**. In scope beyond the pipeline: the
  **DDS UI** and the **Information Model**. Record Viewer is out of scope. The script is `vhp-demo/install.sh`
  (README and SAMPLE-RUN.md beside it). It generates every secret into `/etc/vhp/secrets.env` (open item 7).

## Schemas and data the script needs

"In workspace" means a script already exists under `D:\VHP`. Those scripts may be older than the live
databases, so a schema-only dump of the current test environment is the safer source for each one.

| Database | Needed by | In workspace? | Needed from Sophie |
|---|---|---|---|
| `config` | every component | `endeavour/ConfigManager/database/config-database/mySQL` | nothing (the script writes the rows) |
| `datasteward` | vhp-datasteward | **migrations only** (`vhp-datasteward/deploy/migrations`) | **base schema** (what the migrations apply on top of) |
| `sftpreader` | vhp-sftpreader | `vhp-sftpreader/db/sftpreader-database/src/main/mysql/schema.sql` + `db/migrations` | **`interface_type` and `interface_file_type` rows** (at least the EMIS ones) |
| `admin`, `audit`, `eds`, `ehr`, `publisher_transform`, `publisher_common` | messaging API, queue readers, DDS UI (`publisher_common`: the EMIS transform's code, location, organisation and user DALs, found 2026-11-26) | `endeavour/EDS/src/database/mySQL/{admin,audit,eds,ehr,publisherTransform,publisherCommon}` (old Endeavour scripts) | schema-only dump of the current versions, ideally |
| `subscriber_transform_demo_compass` | subscriber transform | `endeavour/EDS/src/database/mySQL/subscriberTransform` | schema-only dump, ideally |
| `demo_compass` | Compass v2 subscriber (end of the pipeline) | `endeavour/EDS/src/database/mySQL/compass v2 (subscriber)` | schema-only dump, ideally |
| `reference` (`db_reference`) | EMIS transform (`read2_lookup`, `snomed_lookup`), Compass V2 (`postcode_lookup`, `townsend_deprivation_lookup`, `snomed_to_bnf_chapter_lookup`) | schema only, no data | **compressed dump** with every table's DDL; only `read2_lookup` must hold data (README "Data files") |
| `information_model` | vhp-information-model (and any transform lookups) | only a reconstructed test schema (`vhp-information-model/api/src/test/resources/mysql/im-schema-reconstructed.sql`) | **full compressed dump** |
| `coding` | listed among the global config rows in the deployment guide | Postgres script only | confirm whether it's still needed, and its MySQL schema if so |

The seed rows for EMIS99 (`admin.service`, `admin.item`, `admin.active_item`) already exist in [Dev-Reset.sql](Dev-Reset.sql)
and in the deployment guide.

The file names the install expects (`<name>.sql`, `.sql.gz`, `.sql.zst` or `.sql.zip` in the `VHP_DATA_DIR`
folders, or the files of the `REL_TEST_DATA` release) are in [README.md](README.md) "Data files". `logback` is not needed: the test system
uses default logging.

## Hosting the dumps

**Chosen (2026-12-01):** the blank schemas in the `vhp-dbversions` repository, and the `reference` and
`information_model` dumps as `.sql.zip` in vhp-demo's `test-db/`, stored with Git LFS (README "Data files").

The alternative considered: a **private repository** `Voror-Health/vhp-test-data`. Each dump goes up as an asset on a
tagged GitHub Release (`.sql.zst` or `.sql.gz`; at most 2 GiB per asset, so a larger one is split into
`.part-000`, `.part-001`... pieces, which the install joins). The script downloads them with the same read-only
token it uses for the code (`REL_TEST_DATA`) and checks them against the release's `SHA256SUMS`. How to publish
a release and set up the token: [README.md](README.md) "From the private data repository".

An S3 bucket with presigned URLs would also work (the platform already uses S3), but the script doesn't support it.

Either way, the dumps must hold reference data only, never patient data.

## State of the GitHub repositories (checked 2026-11-25)

| Repository | Visibility | Branch with the Java 21 port | Releases / CI |
|---|---|---|---|
| `Voror-Health/DataSteward` | not visible without auth (private or a different name) | ? | ? |
| `Voror-Health/DDS-UI` | public | `voror-java21` (last commit 2026-11-24; `master` is the 2019 Endeavour code). The branch has no `db/` folder, so `vhp-dds-ui/db/migrations` isn't pushed yet | none |
| `Voror-Health/SFTPReader` | public | **none**: `master` (2026-11-07) is the original Endeavour build, not `vhp-sftpreader` | none |
| messaging-api, queuereader, information-model, voror libraries (Casdoor valve), Endeavour libraries | not yet created | | |

None of the repositories has releases or GitHub Actions workflows yet.

**Decided 2026-11-25: CI publishes releases.** The workflows and set-up steps are in `ci/README.md`. A new
repository `Voror-Health/vhp-libraries` publishes the Endeavour and voror libraries to GitHub Packages, plus the
Casdoor valve bundle as a release file. Each app repository publishes its WAR or jar and its DB scripts on a `v*` tag.
The deploy script will pin one tag per repository and check `SHA256SUMS`.

## Open items

1. ~~Release artifacts~~: decided, see above. Still to do: create the repositories and push (`ci/README.md` "One-off set-up").
2. ~~Repository for the Casdoor valve~~: `vhp-libraries`.
3. ~~Target host~~: native Ubuntu 24.04 (decided 2026-11-26).
4. ~~Hostname and TLS~~: DNS name + self-signed TLS from a local CA (decided 2026-11-26).
5. **Sample files:** a synthetic EMIS99 extract (no real patient data); where it lives; its EMIS organisation GUID
   and sharing agreement GUID (for `emis_organisation_map` and `configuration_kvp`).
6. ~~PGP~~: plain `.csv` files skip decryption, so samples can be dropped as they are. The install generates a test key
   pair, and `tools/encrypt-sample.sh` makes `.gpg` copies to test the decrypt step.
7. ~~Secrets~~: generated into `/etc/vhp/secrets.env` (root only).
8. ~~Scope~~: EMIS99 to `demo_compass`, plus the DDS UI and the IM; no Record Viewer.
