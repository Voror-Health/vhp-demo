# VHP demo: quick start

One file, one command. It works the same on an Ubuntu server and in a Docker container. The full reference is
[README.md](README.md).

**You need**

- The bundle, `vhp-demo-<date>.tar.gz`, from whoever runs the demo
- Ubuntu 24.04, x86_64, 8 GB RAM, 20 GB free disk, and internet access (Docker: the same, available to the container)

## 1. Get the bundle onto the machine

**Ubuntu server:** give it a DNS name, and open ports 80, 443 and 8443. Copy the bundle over and log in:

```bash
scp vhp-demo-*.tar.gz <user>@<host>:
ssh <user>@<host>
```

**Docker:** run these where the bundle is (they also work in PowerShell). The image is built from the bundle itself.

```bash
tar -xzf vhp-demo-<date>.tar.gz vhp-demo/docker
docker build -t vhp-demo:ubuntu24 vhp-demo/docker
docker run -d --name vhp-demo --hostname vhp-demo --privileged --cgroupns=private --tmpfs /run --tmpfs /run/lock -p 127.0.0.1:443:443 -p 127.0.0.1:8443:8443 -p 127.0.0.1:22:22 -p 127.0.0.1:3306:3306 vhp-demo:ubuntu24
docker cp vhp-demo-<date>.tar.gz vhp-demo:/root/
docker exec -it -w /root vhp-demo bash
```

If your machine already uses port 22 or 3306, publish `127.0.0.1:2222:22` or `127.0.0.1:3307:3306` instead. Don't change
443 or 8443.

## 2. Install

```bash
tar -xzf vhp-demo-*.tar.gz
cd vhp-demo
sudo ./install.sh
```

A menu asks for the host name and the passwords. Press `i` to install. Any password you leave is generated.

| Password | Signs in |
|---|---|
| Demo | `demouser` to the demo panel, the apps (with DDS UI and DataSteward administrator rights) and RabbitMQ; also the database and service accounts |
| Admin | `vhp-admin` to the apps, with administrator rights |
| Casdoor administrator | `admin` (organisation `built-in`) to Casdoor |

In Docker keep the host name `vhp-test.localhost`: your browser opens it without any set-up.

The install downloads the apps and the two large databases (about 500 MB). It takes about 30 minutes, most of it loading
the databases, and ends by checking itself and starting the EMIS 5.1 test data through the system. If it stops, fix the
cause and run `sudo ./install.sh` again: it keeps your answers and doesn't repeat finished downloads or database loads.

## 3. Use it

| What | Where |
|---|---|
| Front page: shows the demo login, and links to the demo panel | `https://<host name>/` |
| DDS UI | `https://<host name>/vhp-dds-ui/` |
| DataSteward | `https://<host name>/vhp-datasteward/` |
| Casdoor | `https://<host name>:8443/` |
| RabbitMQ | `https://<host name>/rabbitmq/` |

Accept the browser's certificate warning, or trust `https://<host name>/vhp-test-ca.crt`. To see the passwords:

```bash
sudo grep -E '^PW_(DEMO|ADMIN_USER|CASDOOR_ADMIN)=' /etc/vhp/secrets.env
```

Watch the test data go through. A finished run has 5,038 patients and 160,456 observations:

```bash
sudo watch -n 10 ./tools/pipeline-status.sh
```

To run it again, put the databases back and then the files:

```bash
sudo ./tools/reset-pipeline.sh --clear-drop
sudo ./install.sh --only testdata
```

[SAMPLE-RUN.md](SAMPLE-RUN.md) follows each stage, and covers the 8.1 data.

## If something is wrong

- `sudo ./install.sh --only verify` runs the checks again.
- Logs: `/opt/tomcat/logs/catalina.out`, `journalctl -u 'vhp-queuereader@*'`, `journalctl -u casdoor`.
- The host name and passwords can't be changed once installed: start from a fresh machine. In Docker,
  `docker rm -f vhp-demo` (this deletes everything in it) and go back to step 1. `docker stop` / `docker start` keep it.

## Making the bundle

In the workspace:

```bash
bash vhp-demo/build-bundle.sh
```

It writes `vhp-demo/dist/vhp-demo-<date>.tar.gz`. demo3's passwords and client secrets are left out of it: each install
makes its own.
