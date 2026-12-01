# The baseline that tools/reset-pipeline.sh resets to (lib/baseline.sh), taken once while nothing has been
# processed. Kept on re-runs; replace it with: sudo ./tools/baseline.sh --force
# shellcheck shell=bash

. "$HERE/lib/baseline.sh"
if [ -f "$BASELINE_DIR/manifest.tsv" ]; then
    log "Keeping the baseline from $(cat "$BASELINE_DIR/taken_at") ($BASELINE_DIR)"
else
    log "Taking the baseline (Tomcat and the queue readers stop for a moment)"
    stop_writers
    # shellcheck disable=SC2086
    take_baseline $RESET_DATABASES $CONFIG_DATABASES
    start_writers
fi
