#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck source=/dev/null
source "$TEST_SH"

out_dir=$(mktemp -d)
_exit() { rm -rf "$out_dir"; }
trap _exit EXIT

# Ensure output isn't truncated 2nd time it's opened
_trace_two_pids_one_thread() {
    local out a_pid b_pid spy_pid

    "${PHP[@]}" -r 'function trunc_test_a() { sleep(1); } trunc_test_a();' & a_pid=$!

    "$PHPSPY" -T 1 -H 4 -o "$out_dir/out.%d" -P "-P $$ -f 'trunc_[t]est'" 2>/dev/null & spy_pid=$!
    wait "$a_pid"

    "${PHP[@]}" -r 'function trunc_test_b() { sleep(3); } trunc_test_b();' & b_pid=$!
    wait "$b_pid"

    kill -INT "$spy_pid"
    wait "$spy_pid"

    out=$(cat "$out_dir"/out.*)
    test_assert_re pgrep_output_has_a '^1 trunc_test_a ' "$out"
    test_assert_re pgrep_output_has_b '^1 trunc_test_b ' "$out"
}
test_fn=_trace_two_pids_one_thread
test_need_ptrace=1
test_invoke
