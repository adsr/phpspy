#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck disable=SC2069 # ignore redir warning in _phpspy_err
# shellcheck source=/dev/null
source "$TEST_SH"

_phpspy_err() { "$PHPSPY" -O/dev/null -E/dev/null -o /dev/null "$@" 2>&1 >/dev/null; }

# Test `--stats` and `--stats-warn-no-trace-s` with no traces
_no_traces() {
    local err
    err=$(_phpspy_err --stats --stats-warn-no-trace-s=1 --time-limit-ms=1000 \
        --rate-hz=5 --addr-executor-globals=1 \
        -- "${PHP[@]}" -r 'usleep(2000000);')
    test_assert_re stats '^stats_log_report:' "$err"
    test_assert_re no_traces '^stats_log_no_traces' "$err"
}
test_fn=_no_traces
test_invoke
