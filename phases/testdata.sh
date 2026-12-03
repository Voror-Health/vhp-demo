# The EMIS test data (test-data/*.zip). Runs after phase baseline, so the baseline is taken before anything has been
# processed.
#   emis5_1testdata.zip   extracted into /opt/sftpreader/sftp. Populate mode's feed polls that folder (remote_path in
#                         Dev-Populate.sql), so the reader processes it on its next poll
#   emis8_1testdata.zip   copied to /opt/sftpreader as it is, for people to set up themselves (SAMPLE-RUN.md "The 8.1
#                         test data"). It is not extracted: the feed's interface type doesn't know its extra file types,
#                         and one unknown file in the polled folder or its sub-folders stops the reader, 5.1 included
#
# The 5.1 files are encrypted for demo3's PGP key, which only the populate file's configuration_pgp row carries. The
# install's own mode polls another folder and makes its own key (tools/encrypt-sample.sh, SAMPLE-RUN.md), so there they
# are only available. Files already there are kept. To put them back after tools/reset-pipeline.sh --clear-drop:
# sudo ./install.sh --only testdata
# shellcheck shell=bash

TEST_DATA_DIR=${TEST_DATA_DIR:-"$HERE/test-data"}
SFTP_DIR=$SFTPREADER_DIR/sftp

for name in emis5_1testdata.zip emis8_1testdata.zip; do
    zip=$TEST_DATA_DIR/$name
    if [ -f "$zip" ] && is_lfs_pointer "$zip"; then die "$zip is a Git LFS pointer, not the file (README \"Data files\")"; fi
done

zip=$TEST_DATA_DIR/emis5_1testdata.zip
if [ -f "$zip" ]; then
    install -d -m 2775 -o tomcat -g vhp "$SFTP_DIR"
    # Extracted to a folder beside the polled one (same file system), then moved in together, so a poll is unlikely to
    # see half an extract. -j: whatever folders the zip holds, the files go straight into $SFTP_DIR.
    stage=$(mktemp -d "$SFTPREADER_DIR/.testdata.XXXXXX")
    unzip -q -j "$zip" -d "$stage" || { rm -rf "$stage"; die "cannot extract $zip"; }
    copied=0; kept=0
    for f in "$stage"/*; do
        if [ -e "$SFTP_DIR/$(basename "$f")" ]; then rm -f "$f"; kept=$((kept + 1)); continue; fi
        chown tomcat:vhp "$f"; chmod 0664 "$f"
        copied=$((copied + 1))
    done
    if [ "$copied" -gt 0 ]; then mv "$stage"/* "$SFTP_DIR/"; fi
    rmdir "$stage"
    log "EMIS 5.1 test data: $copied file(s) to $SFTP_DIR, $kept already there"
    # The reader polls when it starts, and then only every poll_frequency_seconds (an hour in Dev-Populate.sql).
    if [ "$copied" -gt 0 ] && [ -n "${POPULATE_SQL:-}" ] && systemctl is-active --quiet tomcat; then
        log "Restarting Tomcat, so that the SFTP Reader picks the files up now"
        systemctl restart tomcat
    fi
else
    warn "no $zip; the 5.1 test data is skipped"
fi

zip=$TEST_DATA_DIR/emis8_1testdata.zip
if [ -f "$zip" ]; then
    install -m 0644 -o tomcat -g vhp "$zip" "$SFTPREADER_DIR/"
    log "EMIS 8.1 test data: $SFTPREADER_DIR/emis8_1testdata.zip (not extracted; SAMPLE-RUN.md \"The 8.1 test data\")"
else
    warn "no $zip; the 8.1 test data is skipped"
fi
