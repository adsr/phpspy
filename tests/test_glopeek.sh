#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck source=/dev/null
source "$TEST_SH"

# Test `--peek-global` (globals)
read -r -d '' php_src <<'EOD'
<?php
$GLOBALS['my_global'] = 'test_global';
$_SERVER['FAKE_VAR'] = 121;
$_SERVER['SCRIPT_NAME'] = 'not_real.php';
function f() {
    $a = 42;
    sleep(1);
}
f();
EOD
php_file=$(mktemp)
echo "$php_src" >"$php_file"
test_phpspy_opts=(--limit=0 --peek-global "server.REQUEST_TIME" --peek-global "globals.my_global" --peek-global "server.FAKE_VAR" --peek-global "server.SCRIPT_NAME" --peek-global "server.X" -- "${PHP[@]}" "$php_file")
declare -A test_expected
test_expected[glopeek_server    ]="^# glopeek server.REQUEST_TIME = \d+"
test_expected[glopeek_globals   ]="^# glopeek globals.my_global = test_global"
test_expected[glopeek_server_new]="^# glopeek server.FAKE_VAR = 121"
test_expected[glopeek_server_mod]="^# glopeek server.SCRIPT_NAME = not_real.php"
test_invoke
rm -f "$php_file"

# Test `--peek-global` (server)
export Ez=1 # Hash keys "Ez" and "FY" collide
export FY=2
test_phpspy_opts=(--limit=0 --peek-global "server.Ez" --peek-global "server.FY" -- "${PHP[@]}" -r "sleep(1);")
declare -A test_expected
test_expected[glopeek1]="^# glopeek server.Ez = 1"
test_expected[glopeek2]="^# glopeek server.FY = 2"
test_invoke

# Test `--peek-global` (globals)
read -r -d '' php_src <<'EOD'
$GLOBALS['g'] = str_repeat('x', 1000);
sleep(1);
EOD
test_phpspy_opts=(--limit=0 --peek-global "globals.g" -- "${PHP[@]}" -r "$php_src")
declare -A test_expected
test_expected[glopeek_long]="^# glopeek globals.g = x{1000}$"
test_invoke
test_phpspy_opts=(--limit=0 --peek-buf-size=8 --peek-global "globals.g" -- "${PHP[@]}" -r "$php_src")
declare -A test_expected
test_expected[glopeek_buf_size]="^# glopeek globals.g = x{7}$"
test_invoke
