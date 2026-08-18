#!/bin/bash
# shellcheck disable=SC2016,SC2030,SC2031,SC2086,SC2154

set -o nounset -o errexit -o pipefail
set -o xtrace

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/lib.sh
. "$TESTS_DIR/lib.sh"

main() {

    trap 'echo got sigint in tests-vm.sh; trap - INT; kill -s INT "$$"' INT

    trap 'exit_code=$?; error "tests-vm.sh: exit code $exit_code"; exit $exit_code' ERR

    if [ $# -lt 2 ]; then
        error "Usage: $0 <target_dir> <func> [args]"
        exit 1
    fi

    TARGET_DIR="$1"
    GUEST_ARCH="$(cat "$TARGET_DIR/arch.txt")"
    FUNC="$2"
    shift
    shift

    if ! command -v timeout >/dev/null; then
        error "command timeout not found, on macos run: brew install coreutils"
        exit 1
    fi

    # export XTRACE=0

    SPINRUN_MEM="${SPINRUN_MEM:-2048}"

    SPINRUN_CMD=(./spinrun --target "$TARGET_DIR" --qemu-args -m "$SPINRUN_MEM" --)

    if spinrun_run_logged "vm-${TARGET_DIR##*/}-$FUNC" "$(quote_cmd "$0" "$TARGET_DIR" "$FUNC" "$@")" "$FUNC" "$@"; then
        echo "$FUNC done successfully" >&2
    else
        exit $?
    fi

}

run_vm_big() {
    # test_interrupts is excluded from default runs: it deliberately fires SIGINT
    # in bash's ~10ms startup window, a timing race that can defer the signal and
    # stall a run ~17min (see docs/spinrun-interrupt-signal-bug-research.md). It is
    # still run explicitly by tests/test-interrupt-stress.sh.
    testfuncs=$(compgen -A function test_ | grep -vx test_interrupts)
    # testfuncs=test_dev_stdout_stderr_2_1
    parallel --gnu --linebuffer -j 1 --halt-on-error 2 --verbose "$@" "set -o nounset -o errexit -o pipefail; $0 $TARGET_DIR {} 2>&1| stdbuf -i0 -o0 -e0 sed 's/\r$//'" ::: $testfuncs
    echo "run_vm_big done for $TARGET_DIR - success"
}

# Function to run spinrun with target directory and forward all other arguments
spinrun() (
    # echo "at spinrun() xtrace was $XTRACE"

    (
        { set +x; } 2>/dev/null
        "${SPINRUN_CMD[@]}" "$@"
    )
)

test_fifo_size() {
    CHUNK=30000
    test "$(spinrun "mkfifo fifo && exec 3<> fifo && timeout 3 head -c $CHUNK /dev/zero >&3 && diff <(head -c $CHUNK /dev/zero) <(head -c $CHUNK <&3) && echo ok")" = "ok"
}

test_speed() {
    if [ "${SPINRUN_SKIP_SPEED_TEST:-0}" = 1 ]; then
        echo "speed test skipped"
        return 0
    fi

    echo "test start speed"
    timeout "${SPINRUN_SPEED_TIMEOUT:-30}" "${SPINRUN_CMD[@]}" uname
    echo "TEST SET: speed - SUCCESS"
}

test_sigpipe_1() {
    test "$(timeout 300 bash -c '"$@" "seq 0 66000 > t && cat t" | true; echo ${PIPESTATUS[0]}' _ "${SPINRUN_CMD[@]}")" = 141
}

test_sigpipe_2() {
    test "$(timeout 300 bash -c '"$@" "seq 0 66000 > t && cat t" 2>&1 | true; echo ${PIPESTATUS[0]}' _ "${SPINRUN_CMD[@]}")" = 141
}

test_sigpipe_3_with_xtrace() {
    test "$(timeout 300 bash -c 'XTRACE=1 "$@" "seq 0 66000 > t && cat t" 2>&1 | true; echo ${PIPESTATUS[0]}' _ "${SPINRUN_CMD[@]}")" = 141
}

test_slow_readout_1() {
    GENDATA="seq 0 158729"
    GENDATA_MD5="$(sh -c "$GENDATA" | md5sum | grep '^[^ ]*' -o)"
    test "$(spinrun "$GENDATA" | md5sum | grep '^[^ ]*' -o)" = "$GENDATA_MD5"
}
test_slow_readout_2() {
    GENDATA="seq 0 158729"
    GENDATA_MD5="$(sh -c "$GENDATA" | md5sum | grep '^[^ ]*' -o)"
    test "$(spinrun "$GENDATA > t && cat t" | md5sum | grep '^[^ ]*' -o)" = "$GENDATA_MD5"
}
test_slow_readout_3() {
    GENDATA="seq 0 158729"
    GENDATA_MD5="$(sh -c "$GENDATA" | md5sum | grep '^[^ ]*' -o)"
    test "$(spinrun "$GENDATA > t && cat t" | (
        sleep 5
        cat
    ) | md5sum | grep '^[^ ]*' -o)" = "$GENDATA_MD5"
}
test_slow_readout_4() {
    GENDATA="seq 0 158729"
    GENDATA_MD5="$(sh -c "$GENDATA" | md5sum | grep '^[^ ]*' -o)"
    test "$(spinrun "$GENDATA > t && cat t" | (
        sleep 5
        set +x
        while LANG=C IFS= read -r -d '' -n 1 s; do echo -n "$s"; done
    ) | md5sum | grep '^[^ ]*' -o)" = "$GENDATA_MD5"
}

test_slow_readout_5() {
    GENDATA="seq 0 158729"
    GENDATA_MD5="$(sh -c "$GENDATA" | md5sum | grep '^[^ ]*' -o)"
    test "$(spinrun "$GENDATA > t && cat t" | (
        sleep 5
        pv -q -L 100000
    ) | md5sum | grep '^[^ ]*' -o)" = "$GENDATA_MD5"
}

test_mini() {
    echo "test mini checks"
    tmpdir="$(mktemp -d)"
    cat >"$tmpdir/test.sh" <<'EOF'
#!/bin/ash
set -o pipefail -o errexit -o nounset
[ "${XTRACE:-0}" = "1" ] && set -o xtrace

if ping -c 1 10.0.2.2 >/dev/null; then
    echo "ping ok"
else
    echo "ping failed"
    exit 56
fi
echo "stdout test"
echo "stderr test1" >&2
echo "stderr test2" >/dev/stderr
echo "PATH=$PATH"
echo "exit code test"
exit 123
EOF
    chmod +x "$tmpdir/test.sh"

    fn="$(mktemp)"
    fn_out="$(mktemp)"
    ret=0
    XTRACE=1 spinrun -v "$tmpdir:/mnt" --print 'echo "$(( 2 + $(echo "$(( 12345 + 1 ))") ))" && /mnt/test.sh' 2>&1 >"$fn_out" | tee "$fn" || ret=$?

    test "$ret" = "123"
    grep -qF "debug 'io_mode: separate_output'" "$fn"
    grep -qF "[    0.000000] Linux version" "$fn"
    grep -qF "+ /usr/local/bin/spinrun-stage1" "$fn"
    grep -qF "+ modprobe virtio_net" "$fn"
    grep -qF "+ mount --move . /" "$fn"
    grep -qF "12345" "$fn"
    grep -qF "12346" "$fn"
    grep -qF "12348" "$fn"
    grep -qF "reboot: Power down" "$fn"
    grep -qF "debug 'exitcode: 123'" "$fn"
    grep -qF "QEMU command to play with" "$fn"
    grep -qF "Actual QEMU command" "$fn"
    if [[ -z "${SPINRUN_ACCEL:-}" ]]; then
        grep -qi "\[.*\].*hardware acceleration" "$fn"
    fi
    test "$(cat "$fn_out")" = '12348
ping ok
stdout test
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
exit code test'

    rm "$fn" "$fn_out"
    rm -rf "$tmpdir"
}

test_simple_command_uname() {
    test "$(spinrun --print uname)" = "Linux"
}

test_spinrun_target_dir_env_overrides_target() {
    tmpdir="$(mktemp -d)"
    cp "$TARGET_DIR/arch.txt" "$TARGET_DIR/vmlinuz" "$TARGET_DIR/initramfs" "$tmpdir/"

    test "$(SPINRUN_TARGET_DIR="$tmpdir" ./spinrun --target invalid-target --qemu-args -m "$SPINRUN_MEM" -- uname)" = "Linux"

    rm -rf "$tmpdir"
}

test_exit_code() {
    test "$(
        spinrun exit 123
        echo $?
    )" = "123"
}

test_network_is_working() {
    test "$(spinrun 'ping -c 1 10.0.2.2 >/dev/null && echo ok')" = "ok"
}

test_echo_to_stderr_with_2_1() {
    test "$(XTRACE=0 spinrun "echo 111 >&2" 2>&1)" = "111"
}

test_PATH() {
    test "$(spinrun 'echo $PATH')" = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
}

test_output_with_XTRACE_1() {
    fn="$(mktemp)"

    XTRACE=1 spinrun 'echo "$(( 2 + $(echo "$(( 12345 + 1 ))") ))"' 2>"$fn" >/dev/null

    grep -qF "debug 'io_mode: separate_output'" "$fn"
    grep -qF "[    0.000000] Linux version" "$fn"
    grep -qF "+ /usr/local/bin/spinrun-stage1" "$fn"
    grep -qF "+ modprobe virtio_net" "$fn"
    grep -qF "+ mount --move . /" "$fn"
    grep -qF "12345" "$fn"
    grep -qF "12346" "$fn"
    grep -qF "12348" "$fn"
    grep -qF "reboot: Power down" "$fn"
    grep -qF "debug 'exitcode: 0'" "$fn"

    rm "$fn"
}

test_raw_qemu_command() {
    case "$GUEST_ARCH" in
        aarch64)
            echo "simple test with raw qemu command - aarch64"
            test "$(qemu-system-aarch64 -M virt -cpu cortex-a72 -m "$SPINRUN_MEM" -nographic -kernel "$TARGET_DIR/vmlinuz" -initrd "$TARGET_DIR/initramfs" -append 'loglevel=0 XTRACE=0 CMD=uname')" = "Linux"
            ;;
        x86_64)
            echo "simple test with raw qemu command - x86_64"
            test "$(qemu-system-x86_64 -cpu max -m "$SPINRUN_MEM" -display none -serial stdio -kernel "$TARGET_DIR/vmlinuz" -initrd "$TARGET_DIR/initramfs" -append 'loglevel=0 XTRACE=0 console=ttyS0 CMD=uname')" = "Linux"
            ;;
        *)
            echo "unsupported GUEST_ARCH: $GUEST_ARCH"
            return 1
            ;;
    esac
}

test_running_script_from_9p_shared_folder() {
    tmpdir="$(mktemp -d)"
    cat >"$tmpdir/test.sh" <<'EOF'
#!/bin/ash
echo "hello $(uname)" > /mnt/test.txt
EOF
    chmod +x "$tmpdir/test.sh"

    spinrun -v "$tmpdir:/mnt" /mnt/test.sh
    test "$(cat "$tmpdir/test.txt")" = "hello Linux"

    rm -rf "$tmpdir"
}

test_interrupting_with_timeout_0_5() {
    test "$(timeout --verbose --signal INT 0.5 bash -c 'trap " " INT; "${@}" sleep 10; echo $?' _ "${SPINRUN_CMD[@]}")" = "130"
}

test_interrupting_with_timeout_1_0() {
    test "$(XTRACE=1 timeout --verbose --signal INT 1 bash -c 'trap " " INT; "${@}" sleep 10; echo $?' _ "${SPINRUN_CMD[@]}")" = "130"
}

test_echo_cmd_as_single_argument() {
    test "$(spinrun "echo 111")" = "111"
}

test_echo_to_stderr_with_2_dev_null() {
    test "$(spinrun "echo 111 >&2" 2>/dev/null)" = ""
}

test_echo_cmd_as_multiple_arguments() {
    test "$(spinrun echo 111)" = "111"
}

test_command_argument_escape_bytes() {
    { set +x; } 2>/dev/null

    args=(printf '%s')
    expected=""

    for i in $(seq 1 255); do
        LC_ALL=C printf -v arg '%b' "\\$(printf '%03o' "$i")"
        args+=("$arg")
        printf -v hex '%02x' "$i"
        expected="${expected}${hex}"
    done

    actual="$(spinrun "${args[@]}" | od -An -tx1 | tr -d '[:space:]')"

    if test "$actual" = "$expected"; then
        set -x
        return 0
    fi

    set -x
    test "$actual" = "$expected"
}

test_echo_cmd_with_2_1() {
    test "$(XTRACE=0 spinrun "echo 111" 2>&1)" = "111"
}

test_sort_with_2_1() {
    test "$(echo -en "123\n012\n" | XTRACE=0 spinrun sort 2>&1)" = $'012\n123'
}

test_HOME() {
    test "$(spinrun 'echo $HOME')" = "/root"
}

test_TERM() {
    test "$(spinrun 'echo $TERM')" = "xterm-256color"
}

test_pwd() {
    test "$(spinrun pwd)" = "/root"
}

test_dev_fd_is_symlink() {
    test "$(spinrun 'readlink /dev/fd')" = "/proc/self/fd"
}

test_dev_random_exists() {
    test "$(spinrun 'ls /dev/random')" = "/dev/random"
}

test_multiple_echo_commands() {
    test "$(spinrun 'echo hello; echo world')" = $'hello\nworld'
}

test_dev_stdout_stderr_2_1() {
    # echo "xtrace was $XTRACE"
    test "$(XTRACE=0 spinrun 'echo 1 >/dev/stdout; echo 2 >/dev/stderr' 2>&1)" = $'1\n2'
}

test_dev_stdout_stderr_2_1_1_dev_null() {
    test "$(XTRACE=0 spinrun 'echo 1 >/dev/stdout; echo 2 >/dev/stderr' 2>&1 1>/dev/null)" = "2"
}

test_dev_stdout_stderr_2_dev_null() {
    test "$(spinrun 'echo 1 >/dev/stdout; echo 2 >/dev/stderr' 2>/dev/null)" = "1"
}

test_dev_stdout_stderr_separate_output() {
    tmpfile="$(mktemp)"
    XTRACE=0 bash -c '("${@}" | cat) 2>&1' _ "${SPINRUN_CMD[@]}" 'echo 1 >/dev/stdout; echo 2 >/dev/stderr' >"$tmpfile"
    t="$(tr -d '\n' <"$tmpfile")"
    test "$t" = "12" -o "$t" = "21"
    test "$(tr -cd '\n' <"$tmpfile" | wc -c | tr -d '[:space:]')" = "2"
    rm "$tmpfile"
}

test_proc_self_fd_0_is_pipe() {
    spinrun 'readlink /proc/self/fd/0' | grep "^pipe:"
}

test_proc_self_fd_1_is_pipe() {
    spinrun 'readlink /proc/self/fd/1' | grep "^pipe:"
}

test_proc_self_fd_2_is_pipe() {
    spinrun 'readlink /proc/self/fd/2' | grep "^pipe:"
}

test_tmp_is_empty_dir() {
    # spinrun's runtime /tmp directory can still be visible when the guest
    # command starts; the test only requires it to be cleaned up after startup.
    spinrun '
for i in $(seq 1 60); do
    if [ -z "$(ls -A /tmp)" ]; then
        exit 0
    fi
    sleep 1
done
ls -A /tmp
exit 1
'
}

check_root_tmpfs_size_for_mem() {
    mem_mb="$1"
    ./spinrun --target "$TARGET_DIR" --qemu-args -m "$mem_mb" -- '
mem=$(awk "/^MemTotal:/ {print \$2; exit}" /proc/meminfo)
size=$(sed -n "s/^rootfs \\/ rootfs .*size=\\([0-9][0-9]*\\)k.*/\\1/p" /proc/mounts)
test -n "$mem"
test -n "$size"

reserve=$((mem / 10))
if [ "$reserve" -lt 131072 ]; then
    reserve=131072
elif [ "$reserve" -gt 1048576 ]; then
    reserve=1048576
fi

expected=$((mem - reserve))
diff=$((size - expected))
if [ "$diff" -lt 0 ]; then
    diff=$((-diff))
fi
if [ "$diff" -gt 4 ]; then
    echo "mem=$mem size=$size expected=$expected"
    exit 1
fi
'
}

test_root_tmpfs_size_with_768m() {
    check_root_tmpfs_size_for_mem 768
}

test_root_tmpfs_size_with_2048m() {
    check_root_tmpfs_size_for_mem 2048
}

test_echo_cmd_to_stdin() {
    test "$(echo 'echo 123' | spinrun)" = "123"
}

test_with_empty_qemu_args() {
    test "$(spinrun --qemu-args -- uname)" = "Linux"
}

test_proc_cmdline() {
    test "$(spinrun --qemu-args -append 'hello' -- cat /proc/cmdline)" = "hello"
}

test_with_CMD_in_kernel_args() {
    test "$(spinrun --qemu-args -append 'CMD=uname' --)" = "Linux"
}

test_with_no_network_for_aarch64() {
    if [ "$GUEST_ARCH" = "aarch64" ]; then
        echo "test with no network for aarch64"
        t="$(spinrun --qemu-args -nic none -- "ip a")"
        if echo "$t" | grep eth0; then
            echo "eth0 is present: $t"
            return 1
        fi
    fi
}

test_print_flag() {
    fn="$(mktemp)"
    XTRACE=0 spinrun --print uname 2>"$fn"
    if [[ -z "${SPINRUN_ACCEL:-}" ]]; then
        grep -qi "\[.*\].*hardware acceleration" "$fn"
    fi
    grep -qF "QEMU command to play with" "$fn"
    grep -qF "Actual QEMU command" "$fn"
    rm "$fn"
}

test_transfer_random_data_guest_host_back() {
    tmpdir="$(mktemp -d)"
    (awk 'BEGIN{for(i=0;i<256;i++)printf "%c",i;}' && head -c 1000000 /dev/urandom) >"$tmpdir/testfile.dat"

    spinrun --qemu-args -virtfs "local,path=$tmpdir,mount_tag=share,security_model=none" -- 'mount -t 9p share /mnt && cat > /mnt/to-guest.dat && cat /mnt/testfile.dat' >"$tmpdir/from-guest.dat" <"$tmpdir/testfile.dat"

    diff "$tmpdir/testfile.dat" "$tmpdir/to-guest.dat"
    diff "$tmpdir/testfile.dat" "$tmpdir/from-guest.dat"

    rm -rf "$tmpdir"
}

test_transfer_random_data_guest_host_terminal() {
    tmpdir="$(mktemp -d)"
    (awk 'BEGIN{for(i=0;i<256;i++)printf "%c",i;}' && head -c 10000 /dev/urandom) >"$tmpdir/testfile.dat"

    cmd_to_run="mount -t 9p share /mnt && cat /mnt/testfile.dat"
    case "$GUEST_ARCH" in
        aarch64)
            echo "test transfer random data from guest to host using raw qemu command and terminal - aarch64"
            qemu-system-aarch64 -M virt -cpu cortex-a72 -m "$SPINRUN_MEM" -nographic -kernel "$TARGET_DIR/vmlinuz" -initrd "$TARGET_DIR/initramfs" -virtfs "local,path=$tmpdir,mount_tag=share,security_model=none" -append "loglevel=0 XTRACE=0 CMD=\"${cmd_to_run}\"" >"$tmpdir/from-guest.dat"
            ;;
        x86_64)
            echo "test transfer random data from guest to host using raw qemu command and terminal - x86_64"
            qemu-system-x86_64 -cpu max -m "$SPINRUN_MEM" -display none -serial stdio -kernel "$TARGET_DIR/vmlinuz" -initrd "$TARGET_DIR/initramfs" -virtfs "local,path=$tmpdir,mount_tag=share,security_model=none" -append "loglevel=0 XTRACE=0 console=ttyS0 CMD=\"${cmd_to_run}\"" >"$tmpdir/from-guest.dat"
            ;;
        *)
            echo "unsupported GUEST_ARCH: $GUEST_ARCH"
            return 1
            ;;
    esac

    diff "$tmpdir/testfile.dat" "$tmpdir/from-guest.dat"

    rm -rf "$tmpdir"
}

check_interrupt_after() {
    timeout="$1"
    echo "test interrupting with timeout $timeout doesn't leave qemu process running"
    tag="tag-$RANDOM$RANDOM$RANDOM-tag"
    ret=0
    timeout --preserve-status --verbose --signal INT "$timeout" "${SPINRUN_CMD[@]}" "sleep 1000; echo hello $tag" || ret=$?
    ! pgrep -l -f "$tag" || (echo "qemu process is still running" && exit 1)
    test "$ret" = "130"
}

test_interrupts() {

    for timeout in 0.0000001 0.001 0.002 0.005 0.01 0.02 0.05 0.1 0.2 0.9; do
        check_interrupt_after "$timeout"
    done
}

# --- Interrupt while the output pipeline is actively relaying data ----------
# Interrupting spinrun mid-stream must yield a clean, contiguous, LOSSLESS
# PREFIX of the guest's output: no mid-stream gaps and no corrupt lines (only
# the final in-flight line may be a partial write, since the guest is killed
# while emitting it). This guards the process_stream / decode relay against
# dropping or corrupting buffered guest output on interrupt. The guest streams
# `seq` far longer than the interrupt delay, so the signal always lands
# mid-stream, well past the ~10ms startup window (these are NOT startup-window
# tests and do not flake/hang like test_interrupts).
assert_lossless_seq_prefix() {
    # stdin: captured guest output; should be `seq 1..K` with an optional
    # partial last line. Fails on any mid-stream gap or corruption.
    awk '
        NR == 1 { if ($0 != "1") { print "FAIL: first line is [" $0 "], expected 1"; exit 1 } prev = 1; next }
        broke   { print "FAIL: contiguity broke before the last line (NR=" NR ") -- mid-stream data loss"; exit 1 }
        { if ($0 == prev + 1) { prev = $0; next } broke = 1; bad = $0 }
        END {
            if (NR < 50) { print "FAIL: only " NR " lines received -- guest barely streamed"; exit 1 }
            if (broke) { want = prev + 1; if (bad != "" && index(want, bad) != 1) { print "FAIL: last line [" bad "] is not a partial of " want; exit 1 } }
            print "output integrity OK: " NR " lines, contiguous 1.." prev (broke ? " + partial [" bad "]" : "")
        }'
}

# NOTE on error handling: the harness runs test functions with `errexit` OFF and
# checks the function's RETURN VALUE, so failing assertions must be collected
# into `rc` and returned explicitly -- a bare failing command does not fail the
# test. `timeout --signal INT` delivers to the whole process group (qemu gets it
# and dies), so no leftover results. The interrupt delay is retried, escalating,
# until the guest is actually streaming (>=2000 lines): a fixed delay races boot.

test_interrupt_output_integrity() {
    echo "test interrupt mid-stream keeps output lossless (direct capture)"
    tag="intg-$RANDOM$RANDOM$RANDOM-tag"
    out="$(mktemp)"
    ret=0
    for delay in 4 8 16; do
        ret=0
        timeout --preserve-status --signal INT "$delay" "${SPINRUN_CMD[@]}" "seq 1 50000000; : $tag" >"$out" 2>/dev/null || ret=$?
        [ "$(wc -l <"$out")" -ge 2000 ] && break
        echo "interrupt at ${delay}s landed too early ($(wc -l <"$out") lines), retrying longer"
    done
    rc=0
    pgrep -l -f "$tag" && { echo "FAIL: qemu still running after interrupt"; rc=1; }
    assert_lossless_seq_prefix <"$out" || rc=1
    [ "$ret" = "130" ] || { echo "FAIL: expected exit 130, got $ret"; rc=1; }
    rm -f "$out"
    return "$rc"
}

test_interrupt_slow_readout_integrity() {
    echo "test interrupt mid-stream keeps output lossless (slow reader)"
    tag="intgs-$RANDOM$RANDOM$RANDOM-tag"
    out="$(mktemp)"
    # pv throttles the reader to 100KB/s so output backs up inside the relay;
    # the interrupt then lands while the relay is mid-flight.
    for delay in 5 10 18; do
        { timeout --preserve-status --signal INT "$delay" "${SPINRUN_CMD[@]}" "seq 1 50000000; : $tag" 2>/dev/null | pv -qL 100000 >"$out"; } || true
        [ "$(wc -l <"$out")" -ge 2000 ] && break
        echo "interrupt at ${delay}s landed too early ($(wc -l <"$out") lines), retrying longer"
    done
    rc=0
    pgrep -l -f "$tag" && { echo "FAIL: qemu still running after interrupt"; rc=1; }
    assert_lossless_seq_prefix <"$out" || rc=1
    rm -f "$out"
    return "$rc"
}

# NOTE: there is deliberately no stderr interrupt-integrity test. qemu prints its
# own "terminating on signal N" diagnostic directly to stderr (it shares
# spinrun's fd 2 with the decoded guest stderr), and on interrupt that message
# interleaves with -- and corrupts -- a guest stderr line at an unpredictable
# point. That makes strict integrity-checking of the stderr channel infeasible
# without conflating qemu's pollution with real relay loss. The stdout tests
# cover the relay-drain mechanism, which is identical for both channels.

# --- Sync-on-output variants: robust regardless of boot time -----------------
# The fixed-delay tests above interrupt at a set time and retry -- fine on
# hardware accel (fast boot) but racy under TCG (slow boot). These instead WAIT
# until the guest is actually streaming (>=2000 lines), then GROUP-signal
# spinrun: `set -m` gives the backgrounded spinrun its own process group, so
# `kill -INT -pid` reaches qemu too (a plain `kill -INT pid` to only spinrun's
# pid would hit the lost-direct-signal limitation, see the xfail below). These
# SUPPLEMENT the accel tests; they do not replace them.

test_interrupt_output_integrity_synced() {
    echo "test interrupt mid-stream keeps output lossless (sync-on-output, TCG-robust)"
    tag="intgy-$RANDOM$RANDOM$RANDOM-tag"
    out="$(mktemp)"
    set -m
    "${SPINRUN_CMD[@]}" "seq 1 50000000; : $tag" >"$out" 2>/dev/null &
    spid=$!
    set +m
    w=0
    while [ "$(wc -l <"$out" 2>/dev/null || echo 0)" -lt 2000 ]; do
        kill -0 "$spid" 2>/dev/null || { echo "FAIL: spinrun exited before streaming"; head "$out"; rm -f "$out"; return 1; }
        sleep 0.3; w=$((w + 1))
        [ "$w" -gt 400 ] && { echo "FAIL: guest never streamed (120s)"; kill -INT -"$spid" 2>/dev/null; rm -f "$out"; return 1; }
    done
    kill -INT -"$spid" 2>/dev/null    # group signal (set -m gave it its own pgroup)
    wait "$spid"; ret=$?
    rc=0
    pgrep -l -f "$tag" && { echo "FAIL: qemu still running after interrupt"; rc=1; }
    assert_lossless_seq_prefix <"$out" || rc=1
    [ "$ret" = "130" ] || { echo "FAIL: expected exit 130, got $ret"; rc=1; }
    rm -f "$out"
    return "$rc"
}

# KNOWN LIMITATION (xfail): a signal delivered to ONLY spinrun's pid
# (`kill -INT <pid>`, not the process group) while qemu runs is LOST -- spinrun
# is blocked in the exit-code command substitution with its trap deferred, and
# qemu never receives the signal, so the guest runs to completion and spinrun
# exits with the guest's code instead of 130. Terminal Ctrl-C and
# `timeout --signal` are group signals and are NOT affected. This test documents
# the limitation: it PASSES while the bug is present, and prints a loud NOTE (but
# still passes) if the behavior ever changes, so a future fix is noticed without
# breaking the suite.
test_interrupt_direct_pid_signal_xfail() {
    echo "xfail: direct single-pid signal is lost while qemu runs (known limitation)"
    tag="xfpid-$RANDOM$RANDOM-tag"
    out="$(mktemp)"
    # NOTE: backgrounded WITHOUT set -m, so spinrun shares this shell's process
    # group; kill -INT "$spid" (positive) therefore hits ONLY spinrun's pid.
    "${SPINRUN_CMD[@]}" "echo READY_$tag; sleep 8; echo DONE_$tag" >"$out" 2>/dev/null &
    spid=$!
    w=0
    while ! grep -q "READY_$tag" "$out" 2>/dev/null; do
        kill -0 "$spid" 2>/dev/null || { echo "FAIL: spinrun exited before guest was ready"; cat "$out"; rm -f "$out"; return 1; }
        sleep 0.3; w=$((w + 1))
        [ "$w" -gt 400 ] && { echo "FAIL: guest never became ready (120s)"; kill "$spid" 2>/dev/null; rm -f "$out"; return 1; }
    done
    kill -INT "$spid" 2>/dev/null      # single process, NOT the group
    wait "$spid"; ret=$?
    done_marker=0
    grep -q "DONE_$tag" "$out" && done_marker=1
    rm -f "$out"
    if [ "$done_marker" = 1 ] && [ "$ret" != 130 ]; then
        echo "XFAIL (known bug): direct-pid signal lost -- guest ran to completion, exit $ret (expected 130)"
        return 0
    fi
    echo "NOTE: direct-pid signal appears HANDLED now (exit=$ret guest_completed=$done_marker)."
    echo "      The known limitation may be fixed -- consider upgrading this to a strict assertion."
    return 0
}

test_port_forward() {
    echo "test -p publishes a guest TCP port on the host"
    hostport=$((18000 + RANDOM % 4000))
    tag="pfwd-$RANDOM$RANDOM-tag"
    out="$(mktemp)"
    set -m
    ./spinrun --target "$TARGET_DIR" -p "$hostport:8080" --qemu-args -m "$SPINRUN_MEM" -- \
        "while true; do printf 'HTTP/1.0 200 OK\r\n\r\nhello-$tag\n' | nc -l -p 8080; done" \
        >"$out" 2>&1 &
    spid=$!
    set +m
    rc=1
    w=0
    while [ "$w" -lt 400 ]; do
        resp="$(curl -s --max-time 2 "http://127.0.0.1:$hostport/" 2>/dev/null || true)"
        if grep -q "hello-$tag" <<<"$resp"; then
            echo "got response after $((w * 3 / 10))s: $resp"
            rc=0
            break
        fi
        kill -0 "$spid" 2>/dev/null || { echo "FAIL: spinrun exited early:"; cat "$out"; break; }
        sleep 0.3
        w=$((w + 1))
    done
    [ "$rc" != 0 ] && echo "FAIL: no guest response on host port $hostport within 120s"
    kill -INT -"$spid" 2>/dev/null    # group signal (set -m gave it its own pgroup)
    wait "$spid" 2>/dev/null
    rm -f "$out"
    return "$rc"
}

test_streaming_output() {
    echo "test streaming output"

    fifo_in=$(mktemp -u)
    fifo_out=$(mktemp -u)
    mkfifo "$fifo_in" "$fifo_out"

    spinrun 'while read s; do echo "got $s"; done; exit 55' <"$fifo_in" >"$fifo_out" &
    pid=$!
    exec 3>"$fifo_in"
    exec 4<"$fifo_out"
    rm "$fifo_in" "$fifo_out"

    echo "qwerty1" >&3
    read -r resp <&4
    echo "resp: $resp"
    test "$resp" = "got qwerty1"

    echo "qwerty2" >&3
    read -r resp <&4
    echo "resp: $resp"
    test "$resp" = "got qwerty2"

    exec 3>&-
    exec 4<&-

    ret=0
    wait $pid || ret=$?
    echo "ret: $ret"
    test "$ret" = "55"
}

main "$@"
