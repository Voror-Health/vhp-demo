# Checks the host and the inputs before anything is installed.
# shellcheck shell=bash

. /etc/os-release
[ "${ID:-}" = ubuntu ] && [ "${VERSION_ID:-}" = 24.04 ] || die "this script supports Ubuntu 24.04 only (found ${PRETTY_NAME:-unknown})"
[ "$(uname -m)" = x86_64 ] || die "x86_64 only (Casdoor and Tomcat downloads are pinned for it)"

free_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
[ "$free_gb" -ge 20 ] || warn "only ${free_gb} GB free on /; the reference and IM dumps alone can need several GB"
mem_gb=$(awk '/MemTotal/ {print int($2/1024/1024)}' /proc/meminfo)
[ "$mem_gb" -ge 8 ] || warn "${mem_gb} GB RAM; MySQL, Tomcat (5 webapps), Casdoor and 4 queue readers want 8 GB or more"

[[ "$VHP_HOSTNAME" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "VHP_HOSTNAME '$VHP_HOSTNAME' is not a DNS name"
[[ "$VHP_HOSTNAME" == *.* ]] || warn "VHP_HOSTNAME '$VHP_HOSTNAME' has no dot; browsers may treat it oddly"

for spec in "$REL_LIBRARIES" "$REL_DATASTEWARD" "$REL_DDS_UI" "$REL_SFTPREADER" "$REL_INFORMATION_MODEL" \
            "$REL_MESSAGING_API" "$REL_QUEUEREADER"; do
    [[ "$spec" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+@[A-Za-z0-9_.-]+$ ]] || die "release '$spec' is not owner/repository@tag"
done
if [ -n "${RELEASES_OFFLINE:-}" ]; then
    log "RELEASES_OFFLINE: the releases are taken from $DOWNLOADS/<owner_repo>/<tag>/, not downloaded"
else
    [ -n "${GITHUB_TOKEN:-}" ] || log "No GITHUB_TOKEN: downloading from public repositories"
fi

# The data files (README "Data files"). With REL_TEST_DATA they are downloaded in the releases phase instead.
if [ -z "${REL_TEST_DATA:-}" ]; then
    missing=(); pointers=()
    if [ -n "${REL_DUMPS:-}" ]; then install -d "$HERE/test-db"; fi   # phase releases downloads the dumps into it
    for d in $VHP_DATA_DIR; do [ -d "$d" ] || warn "VHP_DATA_DIR folder $d does not exist"; done
    for entry in "${DATA_FILES[@]}"; do
        IFS='|' read -r base db required <<<"$entry"
        [ -n "${POPULATE_SQL:-}" ] && [ "$base" = sftpreader-interface-types ] && continue   # the populate file has them
        if f=$(data_file "$base") && [ -f "$f" ] && is_lfs_pointer "$f" && will_download "$base"; then continue; fi
        if f=$(data_file "$base"); then
            if [ -f "$f" ] && is_lfs_pointer "$f"; then pointers+=("$f"); fi
        elif [ "$required" = required ] && ! will_download "$base"; then
            missing+=("$base.sql[.gz|.zst|.zip] (database $db)")
        fi
    done
    if [ ${#missing[@]} -gt 0 ]; then
        printf '  %s\n' "${missing[@]}" >&2
        die "missing in $VHP_DATA_DIR (README \"Data files\" says what each one is)"
    fi
    if [ ${#pointers[@]} -gt 0 ]; then
        printf '  %s\n' "${pointers[@]}" >&2
        die "these are Git LFS pointers, not the dumps: install git-lfs (apt install git-lfs), then 'git lfs pull' in the checkout"
    fi
fi
for f in "$HERE"/test-data/*.zip; do
    if [ -f "$f" ] && is_lfs_pointer "$f"; then die "$f is a Git LFS pointer: install git-lfs (apt install git-lfs), then 'git lfs pull' in the checkout"; fi
done
if [ -n "${POPULATE_SQL:-}" ]; then
    [ -f "$POPULATE_SQL" ] || die "POPULATE_SQL: no file $POPULATE_SQL"
    [ -n "${DEMO_HOST_MAP:-}" ] || warn "DEMO_HOST_MAP is empty: $(basename "$POPULATE_SQL")'s rows keep their host names"
    if [ -n "${CASDOOR_EXPORT:-}" ]; then
        if grep -q '__VHP_DEMO_PASSWORD__' "$POPULATE_SQL"; then
            die "$(basename "$POPULATE_SQL") has placeholders for demo3's secrets (it is from the bundle): CASDOOR_EXPORT needs the original file"
        fi
        [ -f "$CASDOOR_EXPORT" ] || die "CASDOOR_EXPORT: no file $CASDOOR_EXPORT (tools/casdoor-export.sh makes it)"
        log "Populate mode: $(basename "$POPULATE_SQL"), with demo3's Casdoor and secrets from $(basename "$CASDOOR_EXPORT")"
    else
        [ -n "${DEMO_PASSWORD:-}" ] && [ ${#DEMO_PASSWORD} -lt 8 ] && die "DEMO_PASSWORD must be 8 characters or more"
        log "Populate mode: $(basename "$POPULATE_SQL"), with this box's own passwords and Casdoor secrets"
    fi
fi
log "Preflight passed: $PRETTY_NAME, ${mem_gb} GB RAM, ${free_gb} GB free, host $VHP_HOSTNAME"
