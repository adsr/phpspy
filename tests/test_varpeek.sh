#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck source=/dev/null
source "$TEST_SH"

# Test `--varpeek` scalar
read -r -d '' php_src <<'EOD'
<?php
function f() {
    $a = 42;
    sleep(1);
}
f();
EOD
php_file=$(mktemp)
echo "$php_src" >"$php_file"
test_phpspy_opts=(--limit=0 --peek-var "a@$php_file:4" -- "${PHP[@]}" "$php_file")
declare -A test_expected
test_expected[varpeek1]="^# varpeek a@$php_file:4 = 42$"
test_invoke
rm -f "$php_file"

# Test `--varpeek` array
read -r -d '' php_src <<'EOD'
<?php
function f() {
    $a = ['k' => 42, 'j' => 'dolphin'];
    sleep(1);
}
f();
EOD
php_file=$(mktemp)
echo "$php_src" >"$php_file"
test_phpspy_opts=(--limit=0 --peek-var "a@$php_file:4" -- "${PHP[@]}" "$php_file")
declare -A test_expected
test_expected[varpeek2]="^# varpeek a@$php_file:4 = k=42,j=dolphin$"
test_invoke
rm -f "$php_file"

# Test `--varpeek` specific line
read -r -d '' php_src <<'EOD'
<?php
function f() {
    $a = 0;
    sleep(1);
    $a = 1;
    sleep(1);
    $a = 2;
    sleep(1);
}
f();
EOD
php_file=$(mktemp -t with-hyphen.XXXXXXXXXX) # hyphen in fname should not be
echo "$php_src" >"$php_file"                 # mistaken for line range
test_phpspy_opts=(--limit=0 --peek-var "a@$php_file:6" -- "${PHP[@]}" "$php_file")
declare -A test_expected
declare -A test_not_expected
test_expected[varpeek_hyphen_a_1]="^# varpeek a@$php_file:\d+ = 1$"
test_not_expected[varpeek_hyphen_a_no_0_or_2]="^# varpeek a@$php_file:\d+ = [02]$"
test_invoke
rm -f "$php_file"

# Test `--varpeek` with small `--peek-buf-size`
read -r -d '' php_src <<'EOD'
<?php
function f() {
    $a = str_repeat('x', 1000);
    sleep(1);
}
f();
EOD
php_file=$(mktemp)
echo "$php_src" >"$php_file"
test_phpspy_opts=(--limit=0 --peek-var "a@$php_file:4" -- "${PHP[@]}" "$php_file")
declare -A test_expected
test_expected[varpeek_long]="^# varpeek a@$php_file:4 = x{1000}$"
test_invoke
test_phpspy_opts=(--limit=0 --peek-buf-size=8 --peek-var "a@$php_file:4" -- "${PHP[@]}" "$php_file")
declare -A test_expected
test_expected[varpeek_buf_size]="^# varpeek a@$php_file:4 = x{7}$"
test_invoke
rm -f "$php_file"
