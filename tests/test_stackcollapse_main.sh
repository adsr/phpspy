#!/bin/bash
# shellcheck disable=SC2034 # ignore seemingly unused test_invoke params
# shellcheck source=/dev/null
source "$TEST_SH"

repo=$(dirname "$(dirname "$TEST_SH")")
collapse="$repo/stackcollapse-phpspy.pl"

# Test stackcollapse (raw traces)
read -r -d '' canned_in <<'EOD'
0 sleep <internal>:-1
1 A::<main> /a/inc.php:1
2 A::m /a/b c;d.php:9
3 <main> /a/b c;d.php:12

0 sleep <internal>:-1
1 <main> <internal>:-1
EOD
read -r -d '' canned_out <<'EOD'
<main>:/a/b_c_d.php;A::m;A::<main>:/a/inc.php;sleep 1
<main>:<internal>;sleep 1
EOD
_canned() {
    test_assert main_canned "$canned_out" \
        "$("$collapse" <<<"$canned_in" | LC_ALL=C sort)"
}
test_fn=_canned
test_invoke

# Test stackcollapse (phpspy output)
tmp_dir=$(mktemp -d)
_exit() { rm -rf "$tmp_dir"; }
trap _exit EXIT
echo '<?php require __DIR__ . "/inc.php";' >"$tmp_dir/entry.php"
echo '<?php class A { function m() { require __DIR__ . "/leaf.php"; } }
(new A())->m();' >"$tmp_dir/inc.php"
echo '<?php sleep(1);' >"$tmp_dir/leaf.php"

_live() {
    local expected_re observed
    expected_re="^<main>:$tmp_dir/entry\.php;"
    expected_re+="<main>:$tmp_dir/inc\.php;"
    expected_re+="A::m;"
    expected_re+="A::<main>:$tmp_dir/leaf\.php;"
    expected_re+="sleep \d+$"
    observed=$(
        "$PHPSPY" -O/dev/null -E/dev/null 2>/dev/null \
            -- "${PHP[@]}" "$tmp_dir/entry.php" | "$collapse"
    )
    test_assert_re main_live "$expected_re" "$observed"
}
test_fn=_live
test_invoke
