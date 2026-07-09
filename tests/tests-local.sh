#!/bin/bash
# shellcheck disable=SC2016,SC2065,SC2086,SC2154

set -o nounset -o errexit -o pipefail
set -o xtrace

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/lib.sh
. "$TESTS_DIR/lib.sh"

main() {

    trap 'exit_code=$?; error "tests-vm.sh: exit code $exit_code"; exit $exit_code' ERR

    if [ $# -lt 1 ]; then
        error "Usage: $0 <func> [args]"
        exit 1
    fi

    FUNC="$1"
    shift

    if ! command -v timeout >/dev/null; then
        error "command timeout not found, on macos run: brew install coreutils"
        exit 1
    fi

    "$FUNC" "$@"
    echo "$FUNC done successfully" >&2
}

run_local_all() {
    testfuncs=$(compgen -A function test_)
    # testfuncs=test_dev_stdout_stderr_2_1
    parallel --gnu --linebuffer -j 1 --halt-on-error 2 --verbose "$@" "set -o nounset -o errexit -o pipefail; $0 {} 2>&1| stdbuf -i0 -o0 -e0 sed 's/\r$//'" ::: $testfuncs
    echo "run_local_all"
}

test_quote_cmd_1() {
    tf="$(mktemp)"
    quote_cmd "a" 'aaa
bbb' 'c$e"' >"$tf"
    if [ "$(cat "$tf")" = "a 'aaa
bbb' 'c\$e\"'" ]; then
        echo 'quote_cmd returned correct value' >&2
    else
        echo 'quote_cmd returned incorrect value:' >&2
        cat "$tf" >&2
        echo >&2
    fi
    rm "$tf"
}

test_quote_cmd_2() {
    test_quote_cmd_1
}

test_quote_cmd_3() {
    tf="$(mktemp)"
    (
        set +x
        quote_cmd "a" 'aaa
+ : bbb' 'c$e"' >"$tf"
    )
    if [ "$(cat "$tf")" = "a 'aaa
+ : bbb' 'c\$e\"'" ]; then
        echo 'quote_cmd returned correct value' >&2
    else
        echo 'quote_cmd returned incorrect value:' >&2
        cat "$tf" >&2
        echo >&2
    fi
    rm "$tf"
}

test_quote_cmd_4() {
    tf="$(mktemp)"
    (
        set -x
        quote_cmd "a" 'aaa
+ : bbb' 'c$e"' >"$tf"
    )
    if [ "$(cat "$tf")" = "a 'aaa
+ : bbb' 'c\$e\"'" ]; then
        echo 'quote_cmd returned correct value' >&2
    else
        echo 'quote_cmd returned incorrect value:' >&2
        cat "$tf" >&2
        echo >&2
    fi
    rm "$tf"
}

test_test_func() {
    tf="$(mktemp)"

    if (
        set +x
        test 'abc
aaa' = 'abc
aaa
bbb' >"$tf" 2>&1
    ); then
        echo "wrong result, test must be false" >&2
        return 1
    else
        echo "correct" >&2
    fi

    if diff "$tf" <(printf "\033[31mtest failed:\033[0m test 'abc
aaa' = 'abc
aaa
bbb'
"); then
        echo "'test' func color output correct"
    else
        echo "'test' func color output incorrect : $tf"
        return 1
    fi
    rm "$tf"
}

test_stdbuf_sed() {
    if (timeout 19 sh -c '(for i in `seq 1 200`; do echo "$i"; sleep 0.1; done)|stdbuf -i0 -o0 -e0 sed -e 's/^/h/'|cat' || true) | head -n 2 | grep h2; then
        echo "buffering ok for 'stdbuf -i0 -o0 -e0 sed'" >&2
    else
        echo "buffering NOT ok for 'stdbuf -i0 -o0 -e0 sed'" >&2
        return 1
    fi
}

test_local_fifo_size() {
    if [ "$(uname)" = "Linux" ]; then
        CHUNK=30000
    else
        CHUNK=8000
    fi
    t="$(mktemp -u)"
    mkfifo "$t"
    exec 3<>"$t"
    if ! timeout 100 head -c $CHUNK /dev/zero >&3; then
        echo "check fifo size failed: write $CHUNK bytes to fifo timeouted" >&2
        exit 1
    fi
    diff <(head -c $CHUNK /dev/zero) <(head -c $CHUNK <&3)
    rm "$t"
}

test_lp_coding_1() {
    t="$(mktemp)"
    t2="$(mktemp)"
    head -c 100000 /dev/random >"$t"
    cat "$t" | overlay/usr/local/bin/spinrun-lp-encode | ./spinrun-lp-decode >"$t2"
    diff "$t2" "$t"
    rm "$t" "$t2"
}

test_lp_coding_2() {
    test "$( (
        printf '00010'
        printf 'aaa'
        sleep 0.1
        printf 'bbb'
        sleep 0.1
        printf 'c'
        sleep 0.1
        printf 'aaa00000'
    ) | ./spinrun-lp-decode)" = "aaabbbcaaa"

    tf="$(mktemp)"
    (
        printf '00010'
        printf 'aaa'
        sleep 0.1
        printf 'bbb'
        sleep 0.1
        printf 'c'
        sleep 0.1
        printf 'aaa00000'
    ) | ./spinrun-lp-decode >"$tf"
    test "$(cat "$tf")" = "aaabbbcaaa"
    rm "$tf"

    test "$(printf '00001a00001a00000' | ./spinrun-lp-decode)" = "aa"
    test "$( (
        printf '00'
        sleep 0.1
        printf '001a00001a00000'
    ) | ./spinrun-lp-decode)" = "aa"

    if (
        printf '00'
        sleep 0.1
        printf '001a00001a12345'
    ) | ./spinrun-lp-decode; then
        echo "must be an error"
        exit 1
    else
        echo "error is good"
    fi

    if (
        printf '00'
        sleep 0.1
        printf '001a00001a'
    ) | ./spinrun-lp-decode; then
        echo "must be an error"
        exit 1
    else
        echo "error is good"
    fi
}

test_help_flag() {

    output="$(./spinrun --help)"
    if [[ $output == Usage:* ]]; then
        echo "usage string is present"
    else
        echo "usage string is not present"
        return 1
    fi

}

test_qemu_supported_versions() {
    tmpdir="$(mktemp -d)"

    if (
        set -o nounset -o errexit -o pipefail

        cat >"$tmpdir/qemu-system-aarch64" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then
    printf '%s\n' "$QEMU_TEST_VERSION_LINE"
    exit 0
fi
echo "$0 should not be executed by test_qemu_supported_versions" >&2
exit 127
EOF
        cp "$tmpdir/qemu-system-aarch64" "$tmpdir/qemu-system-x86_64"
        chmod +x "$tmpdir/qemu-system-aarch64" "$tmpdir/qemu-system-x86_64"

        for version_line in \
            "QEMU emulator version 8.1.0" \
            "QEMU emulator version 8.2.7" \
            "QEMU emulator version 9.2.4" \
            "QEMU emulator version 10.1.0" \
            "QEMU emulator version 11.0.2" \
            "QEMU emulator version 12.0.0"; do
            PATH="$tmpdir:$PATH" QEMU_TEST_VERSION_LINE="$version_line" ./spinrun --help >/dev/null
        done

        for version_line in \
            "QEMU emulator version 7.2.15" \
            "QEMU emulator version 8.0.0"; do
            err="$(mktemp)"
            if PATH="$tmpdir:$PATH" QEMU_TEST_VERSION_LINE="$version_line" ./spinrun --help >/dev/null 2>"$err"; then
                echo "spinrun accepted unsupported QEMU version: $version_line" >&2
                exit 1
            fi
            grep -qF "QEMU version too old" "$err"
            rm "$err"
        done
    ); then
        rm -rf "$tmpdir"
    else
        rm -rf "$tmpdir"
        return 1
    fi
}

main "$@"
