# Puts the EMIS 5.1 test extract (test-data/emis 5.1 test data/*.csv.gpg) in the EMIS feed's drop folder, the
# remote_path of its SFTP Reader configuration (/opt/sftpreader/sftp/ in Dev-Populate.sql), so the reader picks it up
# on its next poll. Runs after phase baseline, so the baseline is taken before anything has been processed.
#
# Populate mode only: the files are encrypted for demo3's PGP key, which only the populate file's configuration_pgp
# row carries. The install's own mode makes its own key (phase seed), so there use tools/encrypt-sample.sh
# (SAMPLE-RUN.md). Files already in the folder are left as they are. To put them back after
# tools/reset-pipeline.sh --clear-drop: sudo ./install.sh --only testdata
# shellcheck shell=bash

TEST_DATA_DIR=${TEST_DATA_DIR:-"$HERE/test-data/emis 5.1 test data"}
if [ -z "${POPULATE_SQL:-}" ]; then
    log "Not populate mode: the test files are encrypted for demo3's key, not this install's; skipped (SAMPLE-RUN.md)"
    return 0
fi
if [ ! -d "$TEST_DATA_DIR" ] || [ -z "$(ls -A "$TEST_DATA_DIR")" ]; then
    warn "no test files in $TEST_DATA_DIR; skipped"
    return 0
fi

# The EMIS feed's local drop folder (a blank hostname makes remote_path a local folder).
dest=$(mysql_value "SELECT s.remote_path FROM sftpreader.configuration_sftp s
                      JOIN sftpreader.configuration c ON c.configuration_id = s.configuration_id
                     WHERE c.software_content_type = 'EMISCSV' AND s.hostname = '' ORDER BY c.configuration_id LIMIT 1")
dest=${dest%/}
[ -n "$dest" ] || die "no EMIS SFTP Reader configuration with a local remote_path in the sftpreader database"
case "$dest" in /*) ;; *) die "the EMIS feed's remote_path '$dest' is not an absolute path" ;; esac
install -d -m 2775 -o tomcat -g vhp "$dest"

# Copied to a folder beside the drop folder first (same file system), then moved in together, so a poll never sees
# half an extract.
stage=$(mktemp -d "$(dirname "$dest")/.testdata.XXXXXX")
copied=0; kept=0
for f in "$TEST_DATA_DIR"/*; do
    [ -f "$f" ] || continue
    if is_lfs_pointer "$f"; then rm -rf "$stage"; die "$f is a Git LFS pointer, not the file (README \"Data files\")"; fi
    if [ -e "$dest/$(basename "$f")" ]; then kept=$((kept + 1)); continue; fi
    install -m 0664 -o tomcat -g vhp "$f" "$stage/"
    copied=$((copied + 1))
done
if [ "$copied" -gt 0 ]; then mv "$stage"/* "$dest/"; fi
rmdir "$stage"
log "Test extract: $copied file(s) copied to $dest, $kept already there (from $TEST_DATA_DIR)"
