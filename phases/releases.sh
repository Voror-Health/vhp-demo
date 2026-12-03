# Downloads the pinned GitHub releases (test-system.env REL_*) into /opt/vhp/releases/<owner_repo>/<tag>/ and checks
# each file against the release's SHA256SUMS. The token, if any, is passed to curl in a config file on a pipe, so it
# never appears in the process list, and it is not sent on to the storage host GitHub redirects downloads to.
# shellcheck shell=bash

gh_curl() {
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        curl -K <(printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN") "$@"
    else
        curl "$@"
    fi
}

# download_release owner/repo@tag dir [required-file-pattern...]
download_release() {
    local spec=$1 dir=$2; shift 2
    local repo tag json names name id url loc
    repo=$(release_repo "$spec"); tag=$(release_tag "$spec")
    # A release that came with the bundle (releases/<owner_repo>/<tag>, made by build-bundle.sh): checked, not downloaded.
    local bundled; bundled="$HERE/releases/$(basename "$(dirname "$dir")")/$(basename "$dir")"
    local offline=${RELEASES_OFFLINE:-}
    if [ -d "$bundled" ]; then
        rm -rf "$dir"; install -d "$dir"; cp "$bundled"/* "$dir/"
        offline=1
    fi
    if [ -n "$offline" ]; then
        # Offline (README "Releases"): the release's files were copied into $dir by hand. Same checks, no download.
        [ -d "$dir" ] || die "RELEASES_OFFLINE: no folder $dir (copy release $repo@$tag's files there)"
        names=$(ls -1 "$dir")
        for pattern in "$@"; do
            grep -q -x -E "$(sed 's/\./\\./g; s/\*/.*/g' <<<"$pattern")" <<<"$names" \
                || die "RELEASES_OFFLINE: $dir has no file matching $pattern (it has: $(tr '\n' ' ' <<<"$names"))"
        done
        [ -f "$dir/SHA256SUMS" ] || die "RELEASES_OFFLINE: $dir has no SHA256SUMS"
        (cd "$dir" && sha256sum -c --quiet SHA256SUMS) || die "checksum mismatch in $dir"
        log "  $repo@$tag: $(grep -c . "$dir/SHA256SUMS") file(s) in $dir, checksums match (not downloaded)"
        return 0
    fi
    json=$(gh_curl -fsS -H "Accept: application/vnd.github+json" "https://api.github.com/repos/$repo/releases/tags/$tag") \
        || die "cannot read release $tag of $repo (does it exist, and can GITHUB_TOKEN read it?)"
    install -d "$dir"
    names=$(jq -r '.assets[].name' <<<"$json")
    for pattern in "$@"; do
        grep -q -x -E "$(sed 's/\./\\./g; s/\*/.*/g' <<<"$pattern")" <<<"$names" \
            || die "release $repo@$tag has no file matching $pattern (it has: $(tr '\n' ' ' <<<"$names"))"
    done
    while read -r id name; do
        [ -f "$dir/$name" ] && [ "$name" != SHA256SUMS ] && continue
        log "  $repo@$tag: $name"
        loc=$(gh_curl -fsS -o /dev/null -w '%{redirect_url}' -H "Accept: application/octet-stream" \
              "https://api.github.com/repos/$repo/releases/assets/$id")
        if [ -n "$loc" ]; then
            curl -fsSL --retry 3 -o "$dir/$name.download" "$loc"
        else
            gh_curl -fsSL --retry 3 -H "Accept: application/octet-stream" -o "$dir/$name.download" "https://api.github.com/repos/$repo/releases/assets/$id"
        fi || die "downloading $name from $repo@$tag failed"
        mv "$dir/$name.download" "$dir/$name"
    done < <(jq -r '.assets[] | "\(.id) \(.name)"' <<<"$json")
    if [ -f "$dir/SHA256SUMS" ]; then
        (cd "$dir" && sha256sum -c --quiet SHA256SUMS) \
            || die "checksum mismatch in $repo@$tag ($dir); if the release's files were replaced, delete the old copies there and run again"
    else
        warn "$repo@$tag has no SHA256SUMS; its files are not checked"
    fi
}

rel_dir() { echo "$DOWNLOADS/$(release_repo "$1" | tr '/' '_')/$(release_tag "$1")"; }

download_release "$REL_LIBRARIES"         "$(rel_dir "$REL_LIBRARIES")"         casdoor-tomcat-valve-tomcat-lib.zip
download_release "$REL_DATASTEWARD"       "$(rel_dir "$REL_DATASTEWARD")"       vhp-datasteward.war '*-db.tar.gz'
download_release "$REL_DDS_UI"            "$(rel_dir "$REL_DDS_UI")"            vhp-dds-ui.war '*-db.tar.gz'
download_release "$REL_SFTPREADER"        "$(rel_dir "$REL_SFTPREADER")"        vhp-sftpreader.war '*-db.tar.gz' 'sftpreader-*.jar' 'bc*.jar'
download_release "$REL_INFORMATION_MODEL" "$(rel_dir "$REL_INFORMATION_MODEL")" vhp-information-model.war
download_release "$REL_MESSAGING_API"     "$(rel_dir "$REL_MESSAGING_API")"     vhp-api.war
download_release "$REL_QUEUEREADER"       "$(rel_dir "$REL_QUEUEREADER")"       'eds-queuereader-*-jar-with-dependencies.jar'

# Optional: the schemas and dumps as a release (README "Data files").
if [ -n "${REL_TEST_DATA:-}" ]; then
    download_release "$REL_TEST_DATA" "${VHP_DATA_DIR%% *}"   # into the first VHP_DATA_DIR folder
fi

# The two big dumps, from Git LFS in a public repository (README "Data files"). The small pointer file in the
# repository gives the size and SHA-256 that the download must match.
for base in ${REL_DUMPS:+$DOWNLOADED_DUMPS}; do
    if f=$(data_file "$base") && ! { [ -f "$f" ] && is_lfs_pointer "$f"; }; then continue; fi
    repo=$(release_repo "$REL_DUMPS"); ref=$(release_tag "$REL_DUMPS"); file=test-db/$base.sql.zip
    pointer=$(curl -fsSL "https://raw.githubusercontent.com/$repo/$ref/$file") || die "cannot read $file from $repo ($ref)"
    sha=$(sed -n 's/^oid sha256://p' <<<"$pointer" | tr -d '\r'); size=$(sed -n 's/^size //p' <<<"$pointer" | tr -d '\r')
    [[ $sha =~ ^[0-9a-f]{64}$ ]] || die "$file in $repo ($ref) is not a Git LFS file"
    log "  $repo@$ref: $file ($((size / 1024 / 1024)) MB)"
    install -d "$HERE/test-db"
    curl -fL --retry 3 --no-progress-meter -o "$HERE/$file.download" "https://media.githubusercontent.com/media/$repo/$ref/$file" \
        || die "downloading $file from $repo failed"
    echo "$sha  $HERE/$file.download" | sha256sum -c --quiet - || die "$file from $repo does not match its SHA-256"
    mv "$HERE/$file.download" "$HERE/$file"
    data_file "$base" >/dev/null || die "$HERE/test-db is not one of the VHP_DATA_DIR folders"
done

# Unpack the database scripts that came with the app releases.
for spec in "$REL_DATASTEWARD" "$REL_DDS_UI" "$REL_SFTPREADER"; do
    d=$(rel_dir "$spec")
    rm -rf "$d/db"; install -d "$d/db"
    tar -xzf "$(compgen -G "$d/*-db.tar.gz" | head -1)" -C "$d/db"
done
log "Releases downloaded to $DOWNLOADS"
