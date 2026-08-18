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

    if spinrun_run_logged "local-$FUNC" "$(quote_cmd "$0" "$FUNC" "$@")" "$FUNC" "$@"; then
        echo "$FUNC done successfully" >&2
    else
        exit $?
    fi
}

run_local_all() {
    testfuncs=$(compgen -A function test_)
    # testfuncs=test_dev_stdout_stderr_2_1
    parallel --gnu --linebuffer -j 1 --halt-on-error 2 --verbose "$@" "set -o nounset -o errexit -o pipefail; $0 {} 2>&1| stdbuf -i0 -o0 -e0 sed 's/\r$//'" ::: $testfuncs
    echo "run_local_all"
}

assert_quote_cmd_output() {
    local tf="$1"
    local expected_old_bash="$2"
    local expected_new_bash="$3"
    local actual

    actual="$(cat "$tf")"
    if [ "$actual" = "$expected_old_bash" ] || [ "$actual" = "$expected_new_bash" ]; then
        echo 'quote_cmd returned correct value' >&2
    else
        echo 'quote_cmd returned incorrect value:' >&2
        cat "$tf" >&2
        echo >&2
        return 1
    fi
}

test_quote_cmd_1() {
    tf="$(mktemp)"
    quote_cmd "a" 'aaa
bbb' 'c$e"' >"$tf"
    assert_quote_cmd_output "$tf" "a 'aaa
bbb' 'c\$e\"'" "a \$'aaa\\nbbb' 'c\$e\"'"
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
    assert_quote_cmd_output "$tf" "a 'aaa
+ : bbb' 'c\$e\"'" "a \$'aaa\\n+ : bbb' 'c\$e\"'"
    rm "$tf"
}

test_quote_cmd_4() {
    tf="$(mktemp)"
    (
        set -x
        quote_cmd "a" 'aaa
+ : bbb' 'c$e"' >"$tf"
    )
    assert_quote_cmd_output "$tf" "a 'aaa
+ : bbb' 'c\$e\"'" "a \$'aaa\\n+ : bbb' 'c\$e\"'"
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

    expected_old_bash="$(printf "\033[31mtest failed:\033[0m test 'abc
aaa' = 'abc
aaa
bbb'
")"
    expected_new_bash="$(printf '\033[31m')test failed:$(printf '\033[0m') test \$'abc\\naaa' = \$'abc\\naaa\\nbbb'"
    actual="$(cat "$tf")"
    if [ "$actual" = "$expected_old_bash" ] || [ "$actual" = "$expected_new_bash" ]; then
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

test_guest_runtime_avoids_mktemp_u() {
    if grep -n "mktemp -u" overlay/usr/local/bin/spinrun-stage2 overlay/usr/local/bin/spinrun-lp-encode; then
        echo "guest runtime scripts must not use mktemp -u" >&2
        return 1
    fi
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

test_help_does_not_require_qemu() {
    tmpdir="$(mktemp -d)"

    if (
        set -o nounset -o errexit -o pipefail

        cat >"$tmpdir/qemu-system-aarch64" <<'EOF'
#!/bin/sh
echo "qemu-system-aarch64 should not be called by --help" >&2
exit 99
EOF
        cp "$tmpdir/qemu-system-aarch64" "$tmpdir/qemu-system-x86_64"
        chmod +x "$tmpdir/qemu-system-aarch64" "$tmpdir/qemu-system-x86_64"

        PATH="$tmpdir:$PATH" ./spinrun --help >/dev/null
    ); then
        rm -rf "$tmpdir"
    else
        rm -rf "$tmpdir"
        return 1
    fi
}

test_qemu_supported_versions() {
    tmpdir="$(mktemp -d)"

    if (
        set -o nounset -o errexit -o pipefail

        target_dir="$tmpdir/target"
        mkdir -p "$target_dir"
        printf 'x86_64\n' >"$target_dir/arch.txt"
        : >"$target_dir/vmlinuz"
        : >"$target_dir/initramfs"

        cat >"$tmpdir/qemu-system-x86_64" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "--version" ]; then
    printf '%s\n' "$QEMU_TEST_VERSION_LINE"
    exit 0
fi
printf '0\n' >&14
exit 0
EOF
        cat >"$tmpdir/qemu-system-aarch64" <<'EOF'
#!/bin/sh
echo "qemu-system-aarch64 should not be called for an x86_64 target" >&2
exit 99
EOF
        chmod +x "$tmpdir/qemu-system-aarch64" "$tmpdir/qemu-system-x86_64"

        for version_line in \
            "QEMU emulator version 8.1.0" \
            "QEMU emulator version 8.2.7" \
            "QEMU emulator version 9.2.4" \
            "QEMU emulator version 10.1.0" \
            "QEMU emulator version 11.0.2" \
            "QEMU emulator version 12.0.0"; do
            PATH="$tmpdir:$PATH" QEMU_TEST_VERSION_LINE="$version_line" SPINRUN_TARGET_DIR="$target_dir" ./spinrun true >/dev/null
        done

        for version_line in \
            "QEMU emulator version 7.2.15" \
            "QEMU emulator version 8.0.0"; do
            err="$(mktemp)"
            if PATH="$tmpdir:$PATH" QEMU_TEST_VERSION_LINE="$version_line" SPINRUN_TARGET_DIR="$target_dir" ./spinrun true >/dev/null 2>"$err"; then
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

test_qemu_args_requires_terminator() {
    err="$(mktemp)"

    if ./spinrun --qemu-args -m 8G true >/dev/null 2>"$err"; then
        echo "spinrun accepted unterminated --qemu-args" >&2
        rm "$err"
        return 1
    fi

    grep -qF -- "--qemu-args must be closed with --" "$err"
    rm "$err"
}

test_publish_rejects_invalid_spec() {
    err="$(mktemp)"

    for bad in garbage 8080 8080:x :80 8080:80/icmp; do
        if ./spinrun -p "$bad" true >/dev/null 2>"$err"; then
            echo "spinrun accepted invalid -p spec '$bad'" >&2
            rm "$err"
            return 1
        fi
        if ! grep -qE "invalid -p spec|requires" "$err"; then
            echo "unexpected error for -p '$bad':" >&2
            cat "$err" >&2
            rm "$err"
            return 1
        fi
    done
    rm "$err"
}

test_publish_conflicts_with_user_nic() {
    err="$(mktemp)"

    for netopt in -nic -netdev -net; do
        if ./spinrun -p 8080:80 --qemu-args "$netopt" none -- true >/dev/null 2>"$err"; then
            echo "spinrun accepted -p combined with $netopt" >&2
            rm "$err"
            return 1
        fi
        grep -qF -- "-p cannot be combined with $netopt" "$err" || {
            cat "$err" >&2
            rm "$err"
            return 1
        }
    done
    rm "$err"
}

test_download_verifies_checksums() {
    tmpdir="$(mktemp -d)"

    if (
        set -o nounset -o errexit -o pipefail

        src="$tmpdir/src"
        bin="$tmpdir/bin"
        out="$tmpdir/out"
        mkdir -p "$src/boot" "$bin"

        printf 'kernel' >"$src/boot/vmlinuz-virt"
        printf 'modules' >"$src/boot/modloop-virt"
        printf 'initramfs' >"$src/boot/initramfs-virt"
        tar -C "$src" -czf "$src/alpine-netboot-3.21.3-x86_64.tar.gz" boot
        printf 'alpine-minirootfs-3.21.3-x86_64.tar.gz\n' >"$src/alpine-minirootfs-3.21.3-x86_64.tar.gz"
        printf 'netboot-sha256  alpine-netboot-3.21.3-x86_64.tar.gz\n' >"$src/alpine-netboot-3.21.3-x86_64.tar.gz.sha256"
        printf 'minirootfs-sha256  alpine-minirootfs-3.21.3-x86_64.tar.gz\n' >"$src/alpine-minirootfs-3.21.3-x86_64.tar.gz.sha256"

        cat >"$bin/curl" <<'EOF'
#!/bin/sh
set -o nounset -o errexit

out=
fail=0
location=0
show_error=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o)
            out="$2"
            shift 2
            ;;
        --fail)
            fail=1
            shift
            ;;
        --location)
            location=1
            shift
            ;;
        --show-error)
            show_error=1
            shift
            ;;
        *)
            url="$1"
            shift
            ;;
    esac
done

test "$fail" = 1
test "$location" = 1
test "$show_error" = 1
cp "$CURL_FIXTURE_DIR/${url##*/}" "$out"
EOF

        cat >"$bin/sha256sum" <<'EOF'
#!/bin/sh
set -o nounset -o errexit

test "$1" = -c
test "$2" = SHA256SUMS
grep -qF "  alpine-netboot-3.21.3-x86_64.tar.gz" SHA256SUMS
grep -qF "  alpine-minirootfs-3.21.3-x86_64.tar.gz" SHA256SUMS
if [ "${SPINRUN_TEST_BAD_CHECKSUM:-0}" = 1 ]; then
    echo "alpine-minirootfs-3.21.3-x86_64.tar.gz: FAILED"
    exit 1
fi
EOF
        chmod +x "$bin/curl" "$bin/sha256sum"

        err="$(mktemp)"
        if PATH="$bin:$PATH" CURL_FIXTURE_DIR="$src" ./download.sh x86_64 "" >/dev/null 2>"$err"; then
            echo "download.sh accepted an empty destination" >&2
            exit 1
        fi
        grep -qF "dest_dir must not be empty or /" "$err"
        rm "$err"

        PATH="$bin:$PATH" CURL_FIXTURE_DIR="$src" ./download.sh x86_64 "$out"

        test "$(cat "$out/arch.txt")" = x86_64
        test "$(cat "$out/vmlinuz-virt")" = kernel
        test "$(cat "$out/modloop-virt")" = modules
        test "$(cat "$out/initramfs-virt")" = initramfs
        test "$(cat "$out/alpine-minirootfs.tar.gz")" = alpine-minirootfs-3.21.3-x86_64.tar.gz

        if PATH="$bin:$PATH" CURL_FIXTURE_DIR="$src" SPINRUN_TEST_BAD_CHECKSUM=1 ./download.sh x86_64 "$out"; then
            echo "download.sh accepted a bad checksum" >&2
            exit 1
        fi

        rm "$bin/sha256sum"
        for cmd in cat cp dirname grep gzip mkdir mv rm rmdir tar; do
            ln -s "$(command -v "$cmd")" "$bin/$cmd"
        done
        cat >"$bin/shasum" <<'EOF'
#!/bin/sh
set -o nounset -o errexit

test "$1" = -a
test "$2" = 256
test "$3" = -c
test "$4" = SHA256SUMS
grep -qF "  alpine-netboot-3.21.3-x86_64.tar.gz" SHA256SUMS
grep -qF "  alpine-minirootfs-3.21.3-x86_64.tar.gz" SHA256SUMS
EOF
        chmod +x "$bin/shasum"

        PATH="$bin" CURL_FIXTURE_DIR="$src" ./download.sh x86_64 "$out"
    ); then
        rm -rf "$tmpdir"
    else
        rm -rf "$tmpdir"
        return 1
    fi
}

main "$@"
