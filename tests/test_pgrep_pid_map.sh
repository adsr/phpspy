#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck source=/dev/null
source "$TEST_SH"

# Ensure `--pgrep` stops retrying a pid after it fails to attach twice
test_deny_after_strikes() {
    local sleep_pid pid_file err
    sleep 10 &
    sleep_pid=$!
    pid_file=$(mktemp)
    echo "$sleep_pid" >"$pid_file"
    err=$(
        timeout 10 "$PHPSPY" --pgrep "--pidfile $pid_file" --threads 1 \
            --time-limit-ms=7000 --stats 2>&1 >/dev/null
    )
    kill "$sleep_pid"
    rm -f "$pid_file"
    test_assert_re pgrep_deny_after_strikes \
        '^stats_log_report: 2 attach\(es\) failed$' "$err"
}
test_fn=test_deny_after_strikes
test_invoke
