# VHP test system: one-host install

**Just want to run it?** [QUICKSTART.md](QUICKSTART.md) is the short guide, for an Ubuntu host or Docker. This file is the
full reference.

`install.sh` builds a complete VHP test system on one **Ubuntu 24.04** host (x86_64, 8 GB RAM or more, 20 GB free):

| Component | How | Where |
|---|---|---|
| Java 21 | `openjdk-21-jdk-headless` (Ubuntu) | `/usr/lib/jvm/java-21-openjdk-amd64` |
| MySQL 8.4 LTS | Oracle's APT repository (Ubuntu 24.04 ships 8.0); root uses `auth_socket` | `127.0.0.1:3306` |
| RabbitMQ | `rabbitmq-server` (Ubuntu) + management plugin | `127.0.0.1:5672` and TLS `:5671`, management `127.0.0.1:15672`, public HTTPS at `https://<host>/rabbitmq/` (nginx) and `:15671` |
| Casdoor `v4.26.0` | native release binary, checksum-pinned | `127.0.0.1:8000`, public at `https://<host>:8443` |
| Tomcat `11.0.27` | apache.org tarball, checksum-pinned | `/opt/tomcat`, `127.0.0.1:8080` |
| nginx | TLS with a certificate from a local test CA | `https://<host>/` (demo panel and apps), `:8443` (Casdoor) |
| VHP webapps | from the pinned GitHub releases | `/vhp-datasteward`, `/vhp-api`, `/vhp-dds-ui`, `/vhp-information-model`, `/vhp-sftpreader/EMIS99` |
| Queue readers | one systemd unit per queue (`vhp-queuereader@inbound` / `protocol` / `transform` / `subscriber`); max heap 2g for inbound readers, 1g for transform, 512m for protocol and subscriber | `/opt/queuereader` |

It then configures one test organisation, **EMIS99**, from an SFTP Reader drop folder through to the Compass
subscriber database `demo_compass`. [SAMPLE-RUN.md](SAMPLE-RUN.md) takes a set of sample files through it.

Nothing listens on a public interface except nginx (80 → 443, 443, 8443) and the RabbitMQ management UI's own port (15671,
HTTPS). The demo panel uses nginx's `/rabbitmq/`, so 15671 needn't be reachable (it isn't in Docker).

## Running it

```bash
sudo ./install.sh                                # setup menu on the first run, then all phases; about 30 minutes
sudo ./install.sh --setup                        # the menu again (before the first install only)
sudo -E ./install.sh --only verify               # the checks again, any time
sudo -E ./install.sh --from config               # re-run from one phase on (after changing test-system.env)
./install.sh --list                              # the phases, in order
```

From a checkout rather than the bundle: `chmod +x install.sh tools/*.sh` first (copies made on Windows lose the execute
bit), put `Dev-Populate.sql` beside `install.sh`, and set `VHP_DATA_DIR` (below).
For private release repositories, `export GITHUB_TOKEN=...` and use `sudo -E`.

**The setup menu** ([lib/setup.sh](lib/setup.sh)) runs when there is no `test-system.env`. It asks for the host name and
the demo, admin and Casdoor administrator passwords, makes `test-system.env` from the example, and writes the passwords
to `/etc/vhp/secrets.env` only (`PW_DEMO`, `PW_ADMIN_USER`, `PW_CASDOOR_ADMIN`). To install without it, write
`test-system.env` by hand. Once Casdoor is installed the menu refuses to run.

**The bundle** ([build-bundle.sh](build-bundle.sh), `dist/vhp-demo-<date>.tar.gz`) holds this folder, the blank schemas
(`schemas/`), `Dev-Populate.sql`, the test data, and under `releases/<owner_repo>/<tag>/` the local build of any app
without a GitHub release (`LOCAL_BUILDS` in the script, none now; phase `releases` takes a release found there instead of
downloading it). It doesn't hold demo3's password, client ids or client secrets: `Dev-Populate.sql` is packed with
`__VHP_DEMO_PASSWORD__`, `__VHP_CLIENT_ID_<app>__` and `__VHP_CLIENT_SECRET_<app>__` in their place
(`lib/populate.py strip`), which phase `config` replaces like any other value ("Populate mode"). `CASDOOR_EXPORT` needs
the original file. The test PGP key, which the test data needs, stays in it.

Phases: `preflight packages tls mysql rabbitmq casdoor tomcat releases schemas config seed apps verify baseline`. Each one
can be run again. Secrets are generated once and kept, SQL files that were loaded are not loaded again
(`vhp_install.loaded`), config rows are rewritten, and the seed uses `INSERT IGNORE`.

`verify` checks the parts it can without processing a file: services running, every service user's token and roles,
DataSteward `hasDPA` / `distributionProjects` for EMIS99, the valves (401 without a token, 410 from the retired
`PostMessage` with one), the SFTP Reader status, the IM client role, and a consumer on each `Vhp*-All` queue.

### Inputs

- **`test-system.env`** (copy of [test-system.env.example](test-system.env.example)): host name, one
  `owner/repository@tag` per release, the data folder, the EMIS GUIDs, and the admin user. No secrets.
- **`GITHUB_TOKEN`** in the environment, only for private repositories: a fine-grained token with *Contents: read* on the release repositories,
  and on the private data repository when `REL_TEST_DATA` is set ("From the private data repository"). It is only
  ever passed to curl through a config file on a pipe, never on a command line, and it is not sent on to the host
  GitHub redirects downloads to.
- **The data files** (next section).

### Secrets

Generated on the first run into **`/etc/vhp/secrets.env`** (root only, `0600`) and reused afterwards:
MySQL user passwords (`PW_MYSQL_*`), RabbitMQ (`PW_RABBIT`), Casdoor `built-in/admin` (`PW_CASDOOR_ADMIN`), the
Casdoor application (`CASDOOR_CLIENT_ID`, `PW_CASDOOR_CLIENT_SECRET`), the service users (`PW_SVC_*`), the admin
user (`PW_ADMIN_USER`) and the test PGP key (`PW_PGP`). The config DB connection for the Java processes is in
`/etc/vhp/config-db.env` (`root:vhp`, `0640`). To change a password: edit `secrets.env`, then run
`--from mysql` (MySQL users), and change it in Casdoor by hand for Casdoor users (Casdoor only seeds users that don't exist).

## Data files

These come from outside the workspace ([PREREQUISITES.md](PREREQUISITES.md)). `VHP_DATA_DIR` lists one or more
folders, searched in order, holding them as `<name>.sql`, `.sql.gz`, `.sql.zst` or `.sql.zip` (a zip holding the one
`.sql`). Or publish them as a release of the private data repository and set `REL_TEST_DATA` (see below). The
install refuses to start without them. `DEFINER` clauses and `USE` / `CREATE DATABASE` lines are stripped as they
are loaded, so each file lands in the database named here.

**In the bundle:** the blank schemas are in `schemas/`; phase `releases` downloads `reference` and `information_model`
into `test-db/` from `REL_DUMPS` (`owner/repository@ref`, default `Voror-Health/vhp-demo@main`, public, Git LFS), and
checks each against the size and SHA-256 in its LFS pointer. No git or git-lfs is needed on the box.

**Where they live now:** the blank schemas in the `vhp-dbversions` repository (`MySQL/<name>.sql`), and the
`reference` and `information_model` dumps in this folder's `test-db/` as `.sql.zip`. Those two are over GitHub's
100 MB file limit, so they are stored with **Git LFS** (`.gitattributes`). Install it before cloning, on the box
and wherever you push from:

```bash
sudo apt install git-lfs && git lfs install      # once per machine; then clone as usual
git lfs pull                                     # in a checkout made before git-lfs was installed
```

Without it the clone holds small pointer files in their place; `preflight` names them and stops. Then
`VHP_DATA_DIR="<vhp-dbversions checkout>/MySQL <vhp-demo checkout>/test-db"`.

| File | Loaded into | What it is | How to make it |
|---|---|---|---|
| `datasteward` | `datasteward` | DataSteward base schema **with its reference rows** (the `database/mysql/datasteward/` scripts of the Voror source). The release's migrations run after it | the scripts concatenated, or `mysqldump --single-transaction datasteward` of a fresh install |
| `sftpreader-interface-types` | `sftpreader` | `INSERT`s for `interface_type` and `interface_file_type`. Must include `EMIS_INTERFACE_TYPE_NAME` | `mysqldump --no-create-info sftpreader interface_type interface_file_type` |
| `admin`, `audit`, `eds`, `ehr`, `publisher_transform`, `publisher_common` | same name | Endeavour core schemas. `publisher_common` holds the EMIS transform's code, location, organisation and user tables | `mysqldump --no-data --single-transaction <db>` of the current test environment |
| `subscriber_transform` | `subscriber_transform_demo_compass` | subscriber transform (ID maps, cohort) | `--no-data` |
| `compass_v2` | `demo_compass` | the Compass v2 schema, with any lookup rows it needs | `--no-data`, plus the lookup tables' data |
| `reference` | `reference` | `db_reference`: every table's DDL, and the rows of `read2_lookup` at least. The EMIS transform fails without them (`docs/db-reference-retirement.md` §2) | the slimmed dump below, or `mysqldump --single-transaction reference \| zstd` |
| `information_model` | `information_model` | **full dump** of the IM database | `mysqldump --single-transaction <im db> \| zstd` |

Dump single databases (no `--databases`) and leave out `--set-gtid-purged=ON`. The files must hold no patient data.

**A smaller `reference`.** For EMIS → Compass v2 only `read2_lookup` must hold rows. If `snomed_lookup`,
`postcode_lookup` + `townsend_deprivation_lookup` or `snomed_to_bnf_chapter_lookup` are empty, the transform still
works and leaves the SNOMED display term, the address's LSOA/MSOA/ward/local authority/Townsend, or the BNF
reference empty. No reader on this path uses the other 16 tables. Keep every table's DDL, since a missing table
fails. From a server holding the full database:

```bash
KEEP="read2_lookup snomed_to_bnf_chapter_lookup"   # add snomed_lookup postcode_lookup townsend_deprivation_lookup for full columns
{ mysqldump --no-data --skip-triggers reference
  mysqldump --no-create-info --skip-triggers --single-transaction reference $KEEP
} | zstd -19 -T0 > reference.sql.zst
```

### From the private data repository

The dumps go up as **assets of a tagged release** in a private repository (e.g. `Voror-Health/vhp-test-data`),
not as files committed to it: git refuses files over 100 MB, and LFS has bandwidth quotas. Phase `releases`
downloads every asset of `REL_TEST_DATA` into `VHP_DATA_DIR`, using the same `GITHUB_TOKEN` as for the code, and
checks them against the release's `SHA256SUMS`. Files already there are not downloaded again. To move to a new
tag, point `REL_TEST_DATA` at it with a new or empty `VHP_DATA_DIR`, drop the databases whose dumps changed
(`vhp_install.loaded` records what was loaded), and run `--from releases`.

An asset can be at most 2 GiB. Split a larger compressed dump into numbered pieces; the install joins them:

```bash
mysqldump --single-transaction information_model | zstd -19 -T0 > information_model.sql.zst
split -b 1900M -d -a 3 information_model.sql.zst information_model.sql.zst.part-   # only if over 2 GiB
rm information_model.sql.zst                                                       # upload the pieces or the file, not both
sha256sum *.sql* > SHA256SUMS
gh release create v2026.11.26 --repo Voror-Health/vhp-test-data --notes "Reference data only, no patient data" \
    SHA256SUMS *.sql*
```

The token is a fine-grained one with the organisation as resource owner, *Only select repositories* (the release
repositories and the data repository), and *Contents: read-only*. If the organisation requires approval of
fine-grained tokens, an owner approves it before it works.

## Releases

`releases` downloads each `REL_*` release into `/opt/vhp/releases/<owner_repo>/<tag>/` and checks its `SHA256SUMS`.
The release workflows in `ci/` produce exactly these files:

| Setting | Repository | Files used |
|---|---|---|
| `REL_LIBRARIES` | vhp-libraries | `casdoor-tomcat-valve-tomcat-lib.zip` → `/opt/tomcat/lib` |
| `REL_DATASTEWARD` | DataSteward | `vhp-datasteward.war`, `*-db.tar.gz` (migrations) |
| `REL_MESSAGING_API` | vhp-messaging-api | `vhp-api.war` |
| `REL_SFTPREADER` | SFTPReader | `vhp-sftpreader.war` (deployed as `vhp-sftpreader#EMIS99.war`), `*-db.tar.gz` (`schema.sql`), `sftpreader-<ver>.jar` + `bc*.jar` → `/opt/sftpreader/` (stand-alone jar for the utilities) |
| `REL_QUEUEREADER` | vhp-queuereader | `eds-queuereader-*-jar-with-dependencies.jar` |
| `REL_DDS_UI` | DDS-UI | `vhp-dds-ui.war`, `*-db.tar.gz` (the `message_formats` config row) |
| `REL_INFORMATION_MODEL` | InformationModel | `vhp-information-model.war` |

**Without GitHub (`RELEASES_OFFLINE=1`).** The phase then downloads nothing: copy each release's files (the ones
above, plus its `SHA256SUMS`) into `/opt/vhp/releases/<owner_repo>/<tag>/` first, for example
`/opt/vhp/releases/Voror-Health_DataSteward/v0.1.0/`. It checks the same file names and checksums. Useful on a box
with no route to GitHub, or to try builds that haven't been released (make each folder as the release workflow in
`ci/` would: the files, `<repo>-db.tar.gz` of the database folders, `sha256sum * > SHA256SUMS`).

## Casdoor

Seeded once from a generated `init_data.json` ([lib/casdoor_init.py](lib/casdoor_init.py)), with
`initDataNewOnly = true`: a restart never re-creates users (without it Casdoor would delete and re-add each one
with a new id, and DataSteward's User Manager is keyed by that id). The file is deleted once Casdoor has started.

- Organisation **`voror`**, one application **`vhp`** used by every webapp's `auth` row. All valves introspect with
  the same application that issues the service tokens. A separate application per app would depend on Casdoor
  accepting another application's tokens, which `docs/casdoor-app-tokens-and-roles.md` lists as unchecked.
  Redirect URLs: `/vhp-datasteward/callback`, `/vhp-dds-ui/callback`, `/vhp-sftpreader/`, `/vhp-information-model/`, each on the host
  name and on `https://127.0.0.1` (in populate mode too).
- Users and roles (password grant for the services, as decided for VHP):

| User | Roles | Used by |
|---|---|---|
| `svc-sftpreader` | `vhp_service`, `vhp_messaging_post` | SFTP Reader → vhp-api `PostMessageAsync`, DataSteward `hasDPA` |
| `svc-messaging-api` | `vhp_service` | vhp-api → DataSteward `hasDPA` |
| `svc-queuereader` | `vhp_service`, `vhp_im_client` | queue readers → DataSteward, IM `/client/*` |
| `svc-dds-ui` | `vhp_service` | DDS UI → DataSteward (subscriber lookups) |
| `ADMIN_USER` (default `vhp-admin`) | `vhp_ui_user`, `vhp_ui_admin`, `vhp_im_api`, `vhp_im_management` | people: DataSteward, DDS UI, SFTP Reader status, IM |

`built-in/admin` (Casdoor's own admin) gets `PW_CASDOOR_ADMIN` through `initAdminPassword`.

### Casdoor sign-in page

Casdoor's sign-in page has the VHP look rather than Casdoor's own: the Voror theme of the apps (navy `#04466b` and white,
navy-black in dark mode, Lato, the VHP tree logo and network motif; `D:\VHP\voror\themes`), a navy
side panel ("Voror Health Platform") on wide screens, and the footer "Voror Health Platform · Voror Health Technologies
Ltd" in place of "Powered by Casdoor". Phones get the form alone, with the logo above it.

- For a live Casdoor, use `vhp-datasteward/frontend/casdoor theme/` (same files, a standalone `casdoor-theme.py`
  with `--org` / `--app`, and the deployment steps in its README). Both are copies of `D:\VHP\voror\themes\casdoor`: change
  the files there and run `D:\VHP\voror\themes\sync.sh`.
- The files are in [templates/casdoor-brand/](templates/casdoor-brand/): `form.css` (Casdoor's `formCss` and
  `formCssMobile`), `side.html` (`formSideHtml`, shown with `formOffset` 4 from 1024 px up), `footer.html`
  (`footerHtml`), the logos (navy, and white for the side panel and Casdoor's dark mode), `favicon.png` and the Lato font files.
  `{{BRAND_URL}}` in them becomes `$CASDOOR_URL/vhp-brand`.
- Casdoor's `logo` and `favicon` columns only hold a 200-character URL, so the images and font are files: nginx serves
  `/var/www/vhp/vhp-brand/` at `/vhp-brand/` on Casdoor's port 8443 ([templates/nginx-vhp.conf](templates/nginx-vhp.conf)).
- [lib/casdoor_theme.py](lib/casdoor_theme.py) writes it into the `casdoor` database (SQL, since `initDataNewOnly`
  never updates an application that already exists): every application outside `built-in` gets the CSS, side panel,
  footer, logos, title "Voror Health Platform" and theme colour, and Password as its only sign-in method (Casdoor v4.26
  shows a tab for every listed method, and the box has no email/SMS provider for "Verification code"); every organisation outside `built-in` gets the logos,
  favicon and theme. Casdoor's admin console (`built-in`, `app-built-in`) keeps its own look. `casdoor_seed`
  ([lib/common.sh](lib/common.sh)) runs it after each seed, so the install's own mode and both populate modes get it,
  and restarts Casdoor once more.
- On a box installed before this: `sudo bash tools/casdoor-theme.sh`. It adds the nginx location if the config lacks
  it (keeping a `.bak-<time>` copy of the old one), installs the files, writes the theme and restarts Casdoor. Re-run it
  after changing anything in `templates/casdoor-brand/`. Applications added later by hand in the Casdoor console get
  the theme on the next run.
- The CSS targets Casdoor v4.26.0's own class names (`login-background`, `login-panel`, `side-image`, `login-form`,
  `login-logo-box`, `login-button`, `#footer`, from `web/src/components/auth/AuthLayout.tsx` and
  `pages/auth/LoginPage.tsx`). Check it after a Casdoor upgrade. Anything it no longer matches falls back to Casdoor's
  default look for that part; nothing stops working. Checked on the Docker box on 2026-12-02 (Casdoor v4.26.0, populate
  mode, 9 applications): sign-in at 1280 px in light and dark mode, sign-in on a phone, and the forgot-password page
  (side panel and footer, no "Sign in" heading). The Voror restyle (2026-12-07, Lato and the apps' colours, set through Casdoor's own colour
  variables) is not yet checked on the box: run `sudo bash tools/casdoor-theme.sh` and look at the sign-in page.

### Casdoor from demo3

[Dev-Populate.sql](Dev-Populate.sql) carries demo3's config rows, which name demo3's Casdoor applications (one per
webapp, with fixed client ids and secrets) and its service users. To recreate that Casdoor instead of the one above:

1. **Export demo3's organisation**, from any machine that reaches its Casdoor (needs `curl` and `jq`). Use the
   access token of a `built-in` admin, or the client id and secret of `app-built-in`:

   ```bash
   CASDOOR_TOKEN=... ./tools/casdoor-export.sh https://demo3auth.discoverydataservice.net:8444 casdoor-export.json
   ```

   It writes the organisation `voror`, its applications (client secrets included), users (with their ids), roles,
   permissions, groups, and any non-default certificates and providers the applications use. Casdoor never
   returns passwords. The file holds client secrets and user details, so it is written `0600`.
2. **Point the install at it** in `test-system.env`: `CASDOOR_EXPORT`, `CASDOOR_USER_PASSWORD` (every exported user
   gets this one password; the demo's users all share one) and `DEMO_HOST_MAP`, which replaces demo3's host names
   in redirect URIs and home pages ([test-system.env.example](test-system.env.example)). This is part of populate
   mode (next section), whose config rows name these applications and users.
3. Phase `casdoor` turns it into `init_data.json` ([lib/casdoor_from_export.py](lib/casdoor_from_export.py)) and
   checks a password-grant token for `CASDOOR_CHECK_USER` through `CASDOOR_CHECK_APP` (default `svc-queuereader`
   through `queuereader`).

Users keep their Casdoor `id`, so DataSteward's User Manager rows and the tokens' `sub` still match. Casdoor ignores
the id when it imports a user, so the phase sets the exported ids back in the `casdoor` database once Casdoor has
started. Applications keep their client ids and secrets, so Dev-Populate's `auth` rows work unchanged. A new Casdoor
makes its own signing key; that's fine, because the valves check tokens by introspection, not against a stored key.

## Populate mode

Builds the box from demo3's configuration: [Dev-Populate.sql](Dev-Populate.sql) in place of the install's own config
rows and seed. Set `POPULATE_SQL` and `DEMO_HOST_MAP` in `test-system.env`; everything else runs as usual. Two ways:

- **This box's own secrets (default).** Dev-Populate.sql stays a plain, working copy of demo3's rows; after loading
  it, phase `config` swaps its secrets for this box's: every `"password"` value in the config rows becomes one demo
  password, and each Casdoor application's client id and secret become a pair derived from a per-box seed (so each
  app has its own, and a re-run gives the same ones). Casdoor is then built from the rows: one application per
  `auth` row `app-name`, every user the rows sign in as, the roles and redirect paths in
  [templates/casdoor-demo.json](templates/casdoor-demo.json), and `ADMIN_USER` as a person to sign in as, with its own
  password `PW_ADMIN_USER` (the demo password on boxes installed before the setup menu). Every other user, MySQL user and
  RabbitMQ user gets the demo password: `DEMO_PASSWORD` if set (8 characters or more), otherwise
  `PW_DEMO`, generated once into `/etc/vhp/secrets.env`. No demo3 export is needed.
- **demo3's Casdoor and secrets as they are:** also set `CASDOOR_EXPORT` and `CASDOOR_USER_PASSWORD` (previous
  section). Nothing is swapped; the box is a copy of demo3, client secrets included.

The roles in `casdoor-demo.json` are a first guess, not yet checked against demo3: an export of demo3
(`tools/casdoor-export.sh`) lists its real roles and members (`jq '.roles[] | {name, users}'`).

What changes, phase by phase:

| Phase | Populate mode |
|---|---|
| `preflight`, `schemas` | the `sftpreader-interface-types` data file isn't needed (Dev-Populate.sql inserts the interface types) |
| `rabbitmq` | TLS listeners on 5671 (AMQP) and 15671 (management) with the host certificate, as demo3's `rabbit` rows use; no `Vhp*-All` queues |
| `casdoor` | own secrets: the organisation only (the rest follows in `config`). With `CASDOOR_EXPORT`: built from the export, user ids set back to demo3's |
| `config` | [phases/populate.sh](phases/populate.sh): loads the file with `DEMO_HOST_MAP` applied, swaps in this box's secrets (unless `CASDOOR_EXPORT`), builds what its rows name (below), then Casdoor's applications, users and roles |
| `seed` | skipped: the service, DataSteward rows and SFTP Reader feed come from the file |
| `apps` | the IM is deployed under the context its rows call (`/information-model`), one SFTP Reader context per `sftpreader.instance` row (`EMIS`), one queue reader per queue reader row (`Inbound-A`, `Protocol-A`, `Transform-A`, `Subscriber-A`) |
| `verify` | each app's service user gets a token through its own Casdoor application (its `datasteward` user through its `auth` row, as the apps do), plus DPA, distribution, valves, SFTP Reader, IM and a consumer on each reader's queue |
| `testdata` | extracts the test data (below); the feed polls the 5.1 set in `/opt/sftpreader/sftp/` |

What phase `config` builds from the rows ([lib/populate.py](lib/populate.py) `plan`, kept as
`/etc/vhp/populate-plan.json`, root only):

- **MySQL users:** every `jdbc:mysql` URL with a username and password (`endeavour`, `admin`, `audit`, `sftpreader`,
  ...) gets that user, with that password, and `ALL` on the database in the URL.
- **RabbitMQ users:** each `rabbit` row's user, as an administrator.
- **Queues:** each queue reader row's `<Queue>`, bound to the exchange before its last `-` with the key after it
  (`VhpInbound-A` ← `VhpInbound`, key `A`), plus each exchange's `-DLE`/`-DLQ`. The file's `global` `routings`
  row sends everything on each exchange to key `A` (one `.*` route per exchange), so the DDS UI lists only these
  four queues. It used to hold demo3's live routing table (77 routes, keys `B`-`H`, `zzBulk-*`, `int_*`, `rsd_*`...),
  whose queues don't exist on a demo box; don't paste it back. Messages sent to a key with no queue go to the DLQ.
- **Folders:** the `storage` and `common_config` paths, each SFTP Reader configuration's `temp_directory` /
  `shared_storage_path`, its `remote_path` (the drop folder, `/opt/sftpreader/sftp`), and `kill_file_location`
  (where the queue readers keep their `.exit` files).
- **`/etc/vhp/layout.env`:** the readers, instances, queues and folders, which phases `apps` and `verify` and the
  reset tools read (the install's own mode writes it too).

**Test data.** Phase `testdata` (after the baseline, in both modes) extracts `test-data/emis5_1testdata.zip` into
`/opt/sftpreader/sftp/`, the folder the populate-mode feed polls (its files are encrypted for demo3's PGP key), so the
reader processes it: the phase restarts Tomcat after adding files, as the reader polls on start and then hourly.
Files already there are kept. `emis8_1testdata.zip` is copied to
`/opt/sftpreader/` as a zip: it needs its own feed settings, and its files in the polled folder would stop the 5.1
feed ([SAMPLE-RUN.md](SAMPLE-RUN.md) "The 8.1 test data"). Both zips are in Git LFS.

It stops before changing anything if the rows disagree: one MySQL or RabbitMQ user with two passwords, or a row that
isn't valid JSON. It warns about rows still naming demo3's hosts.

**Loading the file again.** The first load uses plain `INSERT`s, so a mistake in the file shows. A changed file (or
a changed `DEMO_HOST_MAP`) is loaded again on the next run with `INSERT IGNORE`: config rows are replaced, new rows
are added, rows already there are kept. To replace those too, run [Dev-Reset.sql](Dev-Reset.sql) first, then
`--from config`. (`reset-pipeline.sh` is the quicker way back to the state after the install.)

## In Docker

[docker/Dockerfile](docker/Dockerfile) is Ubuntu 24.04 with systemd, for trying the install in a container. Every test
container publishes 443 (apps), 8443 (Casdoor), 22 (SSH) and 3306 (MySQL), on the machine's own loopback address only:

```bash
docker build -t vhp-demo:ubuntu24 docker
docker run -d --name vhp-demo --hostname vhp-demo --privileged --cgroupns=private --tmpfs /run --tmpfs /run/lock \
    -p 127.0.0.1:443:443 -p 127.0.0.1:8443:8443 -p 127.0.0.1:22:22 -p 127.0.0.1:3306:3306 vhp-demo:ubuntu24
```

Then copy the bundle in and install as on a host ([QUICKSTART.md](QUICKSTART.md)). Docker rewrites `/etc/hosts` at each
start; the unit `vhp-hosts` (phase `tls`, containers only) puts the host name back. A `VHP_HOSTNAME` ending in `.localhost` (`vhp-test.localhost`) opens in
a browser without a hosts entry. Keep 443 and 8443 as they are (the Casdoor redirect URLs name them); if an SSH server or
MySQL on the machine already has 22 or 3306, publish those as 2222 and 3307. MySQL itself still listens on 127.0.0.1 only:
`docker/mysql-forward.service` forwards the container's port to it, so use the MySQL users and passwords of the config
rows. For SSH, set a password or key for `ubuntu` first (`docker exec`).

## Demo panel

[demoROOT/](demoROOT) is deployed as Tomcat's `ROOT` webapp (phase `apps`), as on demo3, so `https://<host>/index.html` is a
panel of links: the DDS UI, Data Steward, Casdoor (`https://<host>:8443/`) and the RabbitMQ management UI
(`https://<host>/rabbitmq/`). The other demo3 pages (Get Structured Record, Record Viewer, Frailty, FHIR and openEHR
testers, the queue reader admin download, the MySQL 8.4 notes) were left out for now; they are in
`D:\VHP\vhp-demo-removed\demoROOT` (not part of this folder).

- **`/`** (`demo-landing.jsp`) is the open front page: it shows the demo username and password, with copy buttons, and
  links to the panel. Anyone who can reach the box can read them (the user's decision, 2026-12-02: it is a demo system;
  demo3 asks for a token in the link).
- **Everything else** asks for that user (Tomcat BASIC auth, role `demo-user`, written to `conf/tomcat-users.xml`).
  The same user signs in to the apps through Casdoor with the same password:

| Mode | Demo user | Password |
|---|---|---|
| populate mode, own secrets | `demouser` (or `DEMO_USER`) | the demo password (`DEMO_PASSWORD` / `PW_DEMO`) |
| populate mode with `CASDOOR_EXPORT` | `demouser` (or `DEMO_USER`; an export of demo3 as it stands names the user `demo3user`, so set `DEMO_USER=demo3user` until demo3's Casdoor is renamed) | `CASDOOR_USER_PASSWORD` |
| the install's own mode | `ADMIN_USER` | `PW_ADMIN_USER` |

- In populate mode `demouser` has `vhp_ui_admin` ([templates/casdoor-demo.json](templates/casdoor-demo.json)), so anyone with
  the front page's login can read and change the config records in the DDS UI, secrets included (the user's decision,
  2026-12-02: one login for everything on a demo system).
- The demo user is a RabbitMQ administrator too, with the same password (phase `apps`). The users of the `rabbit` config
  rows (`admin`, with the demo password in populate mode) and `vhp` / `PW_RABBIT` work as well.
- `{{...}}` in `index.html` and `demo-landing.jsp` are filled in by the install; the files in git hold no passwords.
  User names and passwords may only hold letters, digits and `. _ -`.
- The icons come from the online Font Awesome kit, so the panel needs the browser to reach `kit.fontawesome.com`.
- The box serves 443 (apps, panel and RabbitMQ management) and 8443 (Casdoor), so open those ports.

## TLS

`tls` creates a CA (`/etc/vhp/tls/ca.crt`, 10 years) and a certificate for `VHP_HOSTNAME`, adds the CA to the
system trust store (and with it Java's `cacerts`, so the apps' calls to each other over HTTPS work), and adds
`127.0.0.1 VHP_HOSTNAME` to `/etc/hosts` so those calls stay on the host. Browsers need the CA: download it from
`https://<host>/vhp-test-ca.crt` and trust it, or accept the warning. To use a real certificate, replace
`/etc/vhp/tls/server.crt` / `server.key` and reload nginx.

## Config rows

[lib/config_rows.py](lib/config_rows.py) writes them all (phase `config`). They follow the deployment guide, with
these changes since it was written: the SFTP Reader polls a local folder (`configuration_sftp.hostname` blank,
`remote_path` = `/var/vhp/drop/EMIS99`), storage is local (`/var/vhp/shared`, read by the inbound queue reader),
the IM rows (`information-model` `database`/`auth`, `queuereader` `api` = the IM URL), the DDS UI rows (`auth`,
`datasteward` as `svc-dds-ui`) and `global` `db_publisher_common`.

Not written (nothing in the EMIS99 → Compass path needs them): `logback` and `db_logback` (default logging),
`coding`, `uprn`, `emis_config`, `slack`, `aws`, `metrics`.

## Layout on the host

```
/etc/vhp/secrets.env, config-db.env, tls/, pgp/      secrets, CA, PGP test keys (root / group vhp)
/opt/vhp/releases/<owner_repo>/<tag>/               downloaded releases
/opt/vhp/casdoor/<version>/  (current ->)            Casdoor (conf/app.conf, logs/)
/opt/queuereader/queuereader.jar (-> eds-queuereader-<ver>-jar-with-dependencies.jar)   the queue reader fat jar (the units' working folder)
/opt/queuereader/*.sh, cache/, kill/                demo3's run scripts (Tools), the SNOMED cache, kill/restart/exit files
/opt/sftpreader/sftpreader.jar (-> sftpreader-<ver>.jar), bc*.jar   the SFTP Reader stand-alone jar and the 3 BouncyCastle jars its manifest names
/opt/sftpreader/run.sh, runEmis.sh                  demo3's run scripts (Tools); /opt/setenv.sh gives them JAVA_HOME and the config DB
/opt/sftpreader/sftp/                               the 5.1 test data; populate mode's feed polls it (Dev-Populate.sql)
/opt/sftpreader/temp/, files/                       populate mode: the EMIS feed's temp and storage folders (Dev-Populate.sql)
/opt/sftpreader/emis8_1testdata.zip                 the 8.1 test data, not extracted (SAMPLE-RUN.md)
/opt/tomcat -> /opt/apache-tomcat-11.0.27            Tomcat (logs/catalina.out)
/var/vhp/drop/EMIS99/                                the install's own mode: the SFTP Reader's "remote" folder: put sample files here
/var/vhp/shared/, /var/vhp/sftpreader/tmp/           stored and temporary batch files
/var/vhp/baseline/                                   the reset baseline: one dump per table + manifest.tsv (root only)
```

## Tools

| Script | What it does |
|---|---|
| [tools/pipeline-status.sh](tools/pipeline-status.sh) | one screen of batch, exchange, queue and Compass counts (`watch -n 10` it) |
| [tools/reset-pipeline.sh](tools/reset-pipeline.sh) | puts the databases, batch files and queues back to the baseline (next section); `--dry-run` lists what a run changed |
| [tools/baseline.sh](tools/baseline.sh) | takes (or with `--force` replaces) the baseline the reset goes back to |
| [tools/encrypt-sample.sh](tools/encrypt-sample.sh) | makes `.gpg` copies of sample files, signed and encrypted with the test keys |
| [tools/casdoor-theme.sh](tools/casdoor-theme.sh) | gives an installed box's Casdoor sign-in page the VHP look, or re-applies it ("Casdoor sign-in page") |
| [tools/casdoor-export.sh](tools/casdoor-export.sh) | exports a Casdoor organisation (demo3's) for phase `casdoor` to rebuild ("Casdoor from demo3") |
| `/opt/sftpreader/run.sh <instance> [<command> ...]` | the SFTP Reader as a stand-alone jar, as on demo3 ([templates/sftpreader](templates/sftpreader); `runEmis.sh` = `run.sh EMIS`). With a command, one of its utilities (`DecryptGpg`, `CheckForBulks`, ...). Without one it runs the reader, which it refuses while the instance's WAR runs in Tomcat (the feed would be read twice). Runs Java as `tomcat` |
| `/opt/queuereader/kill.sh <config>`, `killAll.sh` | demo3's kill files: the reader finishes its message and stops; systemd leaves it stopped (`systemctl start vhp-queuereader@<config>` to start it). `killAll.sh` covers this box's readers (`QUEUE_READERS` in `/etc/vhp/layout.env`), not demo3's list |
| `/opt/queuereader/restart.sh <config> [quiet\|loud]`, `restartAll.sh` | restart files: the reader stops after its message and systemd starts it again 30 seconds later (quiet and loud only differed in demo3's Slack alert) |
| `/opt/queuereader/runQueueReader.sh <config> [heap]` | a reader in the foreground, by hand; refused while its unit runs. The heap defaults to the unit's |
| `/opt/queuereader/dumpRawDataForResourceId.sh`, `dumpRawDataForSubscriberId.sh` | demo3's utilities: the raw source data behind a FHIR resource or a subscriber row |
| `/opt/queuereader/runSubscriberFullLoad.sh <service id> [subscriber...]` | `SubscriberFullLoad`: queues a service's whole record for the subscribers (default `demo_compass`). demo3's copy passed arguments the reader doesn't accept |
| `/opt/queuereader/tidyFiles.sh` | deletes heap dumps and JVM crash logs in `/opt/queuereader` (demo3's `tidyFiles.sh` + `crashcleanup.sh`) |

The scripts in `/opt/sftpreader` and `/opt/queuereader` read `/opt/setenv.sh` (Java and the config database, from
`/etc/vhp/config-db.env`), so run them with `sudo`; Java runs as the user the service runs as. Their sources are
[templates/sftpreader](templates/sftpreader) and [templates/queuereader](templates/queuereader), adapted from demo3's
copies. Not carried over: the `deploy*.sh` scripts (Endeavour's S3 bucket), `alertToSlack.sh` and the Slack alerts,
`runNohup.sh` / `runDelayedNohup.sh` (systemd runs and restarts the readers), the SFTP Reader's `restart.sh` and
`runEmis8` / `runOther` / `runTPP` / `runVision` (instances and units this box doesn't have), and
`runSubscriberAllProtocolService.sh` (the ported reader has no `SubscriberFullLoadAllProtocolServices` command).

## Resetting the demo

A reset puts the box back to a **baseline**: a snapshot of every table of the demo databases, taken while nothing
has been processed. The install takes it as its last phase (`baseline`); `tools/baseline.sh --force` replaces it,
for example after changing the seed or loading newer reference data.

[tools/reset-pipeline.sh](tools/reset-pipeline.sh) then compares every table with the baseline
(`CHECKSUM TABLE` and `AUTO_INCREMENT`, [lib/baseline.sh](lib/baseline.sh)). It reloads the tables that differ,
drops tables created since the baseline and recreates any that have gone. It also deletes the stored and temporary
batch files, purges the `Vhp*` queues, removes the queue readers' `.exit`, `.kill` and `.restart` files, and restarts Tomcat and the readers,
which clears the apps' in-memory caches.

Nothing depends on a list of tables. [Dev-Reset.sql](Dev-Reset.sql) truncated about 60 tables, but the pipeline code
writes about 170. Among those the EMIS99 run can reach and the list missed: the EMIS caches in `publisher_common`
(`emis_clinical_code`, `emis_drug_code`, `emis_location`, `emis_organisation`, `emis_user_in_role`,
`emis_admin_resource_cache`), `eds.patient_search_*`, `audit.exchange_subscriber_*_audit` and `transform_warning`, the
subscriber transform's `core_id_map` / `pseudo_id_map`, `sftpreader.emis_organisation_map`, `admin.service` updates,
and concept ids the IM creates. Truncating also emptied tables that had seed rows, such as `admin.service`, which is
why the file re-inserted EMIS99. `Dev-Reset.sql` is kept for reference only.

```bash
sudo ./tools/reset-pipeline.sh --dry-run          # which tables a run changed; changes nothing
sudo ./tools/reset-pipeline.sh                    # reset (asks first; --yes to skip the question)
sudo ./tools/reset-pipeline.sh --clear-drop       # ...and empty the drop folder
sudo ./install.sh --only testdata                # populate mode: put the EMIS test extract back in the drop folder
sudo ./tools/reset-pipeline.sh --include-config   # ...and put back the config and datasteward databases
```

Casdoor is never reset. The config and DataSteward databases are only reset with `--include-config`, since they
hold settings people change on purpose. Checking `reference` and `information_model` reads every row; on large dumps
that takes a while. Leave them out of `RESET_DATABASES` if runs don't write to them (the dry run shows whether they do).

**On a box install.sh didn't build** (the existing demo box): copy [reset.env.example](reset.env.example) to
`reset.env`, set its databases, folders, services and MySQL login, then run
`sudo ./tools/baseline.sh --env reset.env` once while the box is clean, and
`sudo ./tools/reset-pipeline.sh --env reset.env` after each run.

## Troubleshooting

| Symptom | Look at |
|---|---|
| a phase fails | re-run it alone: `sudo -E ./install.sh --only <phase>` |
| Casdoor | `journalctl -u casdoor`, `/opt/vhp/casdoor/current/logs/casdoor.log` |
| webapps | `/opt/tomcat/logs/catalina.out` (start-up errors name the missing config row) |
| queue readers | heap: readers whose config id starts with `inbound` (any case) get `-Xmx2g` and `transform` `-Xmx1g` (drop-in `/etc/systemd/system/vhp-queuereader@<config>.service.d/heap.conf`), the others the unit's 512m. A reader that runs out restarts (`CrashOnOutOfMemoryError`); raise it with `systemctl edit vhp-queuereader@<config>` → `[Service]` `Environment=QR_HEAP=1g`, then restart it. Logs: `journalctl -u vhp-queuereader@<queue>`; a reader that stops with "exited, status=0/SUCCESS" either found a kill file (`kill.sh`) or gave up on an exchange after all its attempts (it calls `System.exit(1024)`, which Linux reports as 0); `/opt/queuereader/kill/<queue>.exit` holds the real code (0 or 1024). It is not restarted |
| a queue stops draining, and the reader's journal shows `PRECONDITION_FAILED - delivery acknowledgement on channel 1 timed out` | RabbitMQ's consumer timeout (30 minutes by default) closed the reader's channel while a long exchange (an EMIS bulk) was being processed: the message went back on the queue and the reader, still running, consumes nothing more. Phase `rabbitmq` turns the timeout off (`/etc/rabbitmq/advanced.config`: `[{rabbit, [{consumer_timeout, undefined}]}].`); on a box installed before 2026-12-04, write that file, `systemctl restart rabbitmq-server`, then restart the readers. The requeued exchange is processed again |
| 401/403 between apps | `./install.sh --only verify` shows which service token lacks which role |
| the deployment guide's failure table | `docs/Voror Health Platform Deployment Guide.docx`, "Known failure signatures" |

## Not verified

**Run in an Ubuntu 24.04 container on 2026-11-26** (systemd as PID 1, `--privileged`), with every phase except
`releases`. Two things were stand-ins: the local builds were staged in `/opt/vhp/releases` in place of the releases,
and the data files were `mysqldump --no-data` dumps of the `endeavour/EDS` and DataSteward schema scripts. Every
phase passed and all 31 `verify` checks passed: DataSteward DPA and project lookups, the valve and roles on every
webapp, the Casdoor roles in the JWTs and a consumer on all four queues. The reset (`tools/reset-pipeline.sh`)
was also run there: `systemctl`, the queue purge, the `.exit` files and the batch folders.
**Populate mode, run in the same kind of container on 2026-12-01**, with the real `vhp-dbversions` dumps (line
endings converted to LF) except `reference` and `information_model` (stand-ins), Dev-Populate.sql, and a stand-in
Casdoor export built from Dev-Populate's `auth` rows (nine applications, its eight users; the roles were a guess). As
it stands, Dev-Populate.sql stops the `config` phase, as it should, on two of its own rows: `queuereader`/`rabbit` has
a different password for `admin` than the other `rabbit` rows, and `queuereader`/`publisher_a` isn't valid JSON. With
those two fixed in a copy, every phase passed and every `verify` check passed (tokens for each app's service user
through its own application, DPA, distribution, valves, SFTP Reader instance `EMIS`, IM at `/information-model`, a
consumer on each `-A` queue; the readers connect to RabbitMQ over TLS on 5671). The reset was run too. The install's
own mode was run again afterwards: all 31 checks still pass.

**Populate mode with the box's own secrets, run on 2026-12-01** (same container set-up, the fixed Dev-Populate.sql,
no export): 19 values swapped (the passwords and 9 applications' client ids and secrets), Casdoor built from the rows
with 9 applications and 8 users plus the admin, and every `verify` check passed. None of demo3's password or client
secrets were left in the config rows, MySQL refused demo3's password, and a second run kept the same client ids. The
install's own mode was run again after these changes: all checks pass.

**Full run, 2026-12-02** (container from `docker/`, populate mode, the real `reference` and `information_model` dumps,
the GitHub releases of vhp-libraries, DataSteward, DDS-UI; local builds of the SFTP Reader (with the BouncyCastle fix),
queue reader, IM and messaging API, which had no usable release): the install ran through without help and all 46
`verify` checks passed. The 5.1 test extract then went from the drop folder to `demo_compass` (5,038 patients, 160,456
observations, no transform or send errors), and the reset put it all back (4.5 minutes, 63 tables).

**From the bundle, 2026-12-02** (fresh container, setup menu, populate mode, every release from GitHub except the
messaging API): the install took 28 minutes and all 46 `verify` checks passed, the 5.1 test extract gave 5,038 patients
and 160,456 observations with no transform or send errors, none of `Dev-Populate.sql`'s password, client ids or secrets
was left on the box, and `verify` passed again after `docker restart`.

Still to check on the first real box:
- the roles in `templates/casdoor-demo.json` against demo3's (they are a guess), and populate mode with demo3's real
  Casdoor export;
- an install with the messaging API from its GitHub release (v0.1.0; the runs above used a local build);
- the schemas and seed against the real dumps. The Endeavour stand-ins are schema only and partial (eds had only
  7 tables). The DataSteward seed did load into the merged base schema from `D:\OpenCode\VHP\database\mysql\datasteward`
  plus the release's migrations;
- the whole EMIS99 run in the install's own mode (SAMPLE-RUN.md); populate mode's has been run (above).
