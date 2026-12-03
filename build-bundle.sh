#!/usr/bin/env bash
# Makes dist/vhp-demo-<date>.tar.gz: the one file to copy to a server (QUICKSTART.md). It holds the installer, the
# blank schemas, Dev-Populate.sql, the EMIS test data, and the local build of any app without a GitHub release.
# Not in it, and downloaded by the install: the GitHub releases, the reference and information_model dumps, Ubuntu
# packages, Tomcat and Casdoor.
#
#   bash build-bundle.sh        Git Bash or Linux, in the workspace (beside vhp-dbversions)
#
# demo3's password, client ids and client secrets are not in it: Dev-Populate.sql is packed with __VHP_...__
# placeholders, which each install replaces with its own (lib/populate.py strip and rotate). Your copy is not changed.
set -euo pipefail
cd "$(dirname "$0")"
die() { echo "ERROR: $*" >&2; exit 1; }

# Local builds for the bundle, for an app without a GitHub release: "test-system.env.example setting|file", for example
# "REL_MESSAGING_API|../vhp-messaging-api/target/vhp-api.war". None now: every app has a release.
LOCAL_BUILDS=()
SCHEMAS=../vhp-dbversions/MySQL

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
b=$work/vhp-demo; mkdir "$b"
cp -r install.sh lib phases templates tools demoROOT docker test-data ./*.md ./*.example "$b/"
rm -rf "$b/lib/__pycache__"
PY=$(command -v python3 || command -v python) || die "no python"
"$PY" -c '' 2>/dev/null || PY=python   # Windows: python3 may only be the Microsoft Store stub
"$PY" lib/populate.py strip Dev-Populate.sql > "$b/Dev-Populate.sql" || die "could not strip Dev-Populate.sql"
mkdir "$b/schemas"
for n in admin audit eds ehr publisher_transform publisher_common subscriber_transform compass_v2 datasteward; do
    [ -f "$SCHEMAS/$n.sql" ] || die "no $SCHEMAS/$n.sql"
    cp "$SCHEMAS/$n.sql" "$b/schemas/"
done
for entry in "${LOCAL_BUILDS[@]}"; do
    IFS='|' read -r name file <<<"$entry"
    [ -f "$file" ] || die "no $file (build it first)"
    spec=$(sed -n "s/^$name=//p" test-system.env.example | tr -d '\r')
    [[ $spec == */*@* ]] || die "test-system.env.example has no $name=owner/repository@tag"
    repo=${spec%@*}; d=$b/releases/${repo//\//_}/${spec##*@}
    mkdir -p "$d"; cp "$file" "$d/"
    (cd "$d" && sha256sum -- "$(basename "$file")" | sed 's/ \*/  /' > SHA256SUMS)
done
for f in "$b"/test-data/*.zip; do
    if head -c 7 "$f" | grep -q '^version'; then die "$(basename "$f") is a Git LFS pointer: git lfs pull first"; fi
done

# Linux line endings, whatever the checkout has.
find "$b" -type f \( -name '*.sh' -o -name '*.py' -o -name '*.sql' -o -name '*.example' -o -name '*.service' -o -name '*.conf' \
    -o -name '*.xml' -o -name '*.json' -o -name Dockerfile \) -print0 | xargs -0 sed -i 's/\r$//'

mkdir -p dist
out=dist/vhp-demo-$(date +%Y-%m-%d).tar.gz
# Two passes, so that the scripts are executable and the rest isn't, also when made on Windows.
(cd "$work" && find vhp-demo -type f \( -name install.sh -o -path '*/tools/*.sh' \) | LC_ALL=C sort > x.lst
 find vhp-demo -type f | LC_ALL=C sort | LC_ALL=C comm -23 - x.lst | grep -v '/Dev-Populate\.sql$' > f.lst
 tar -cf b.tar --owner=0 --group=0 --numeric-owner --mode=0755 -T x.lst
 tar -rf b.tar --owner=0 --group=0 --numeric-owner --mode=0644 -T f.lst
 tar -rf b.tar --owner=0 --group=0 --numeric-owner --mode=0600 vhp-demo/Dev-Populate.sql
 gzip -f b.tar)
mv "$work/b.tar.gz" "$out"
echo "$out  ($(du -h "$out" | cut -f1))"
