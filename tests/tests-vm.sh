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

    "$FUNC" "$@"

    echo "$FUNC done successfully" >&2

}

run_vm_big() {
    testfuncs=$(compgen -A function test_)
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
    test "$(timeout 300 bash -c './spinrun "seq 0 66000 > t && cat t" | true; echo ${PIPESTATUS[0]}')" = 141
}

test_sigpipe_2() {
    test "$(timeout 300 bash -c './spinrun "seq 0 66000 > t && cat t" 2>&1 | true; echo ${PIPESTATUS[0]}')" = 141
}

test_sigpipe_3_with_xtrace() {
    test "$(timeout 300 bash -c 'XTRACE=1 ./spinrun "seq 0 66000 > t && cat t" 2>&1| true; echo ${PIPESTATUS[0]}')" = 141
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
    grep -qi "\[.*\].*hardware acceleration" "$fn"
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
    test "$(spinrun 'ls /tmp')" = ""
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
    grep -qi "\[.*\].*hardware acceleration" "$fn"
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
