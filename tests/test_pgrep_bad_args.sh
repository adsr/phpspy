#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck source=/dev/null
source "$TEST_SH"

# Ensure `--pgrep` with bad args fails fast
test_bad_args() {
    local exit_code
    "$PHPSPY" --pgrep 'aaa bbb' --threads 1 -i 1 &>/dev/null
    exit_code=$?
    test_assert pgrep_bad_args_exit 1 "$exit_code"
}
test_fn=test_bad_args
test_invoke
