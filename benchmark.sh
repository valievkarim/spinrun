#!/bin/bash
# shellcheck disable=SC2016

set -o nounset -o errexit -o pipefail
[ "${XTRACE:-0}" = "1" ] && set -o xtrace

/usr/bin/time -o /dev/null -p true || {
    echo /usr/bin/time not working
    exit 1
}
command -v timeout >/dev/null || {
    echo "command timeout not found, on macos run: brew install coreutils"
    exit 1
}

TASK="$1"
RUNS="${2:-5}"
TIMEOUT="${3:-300}"

mkdir -p "tmp"
exec 4>"tmp/benchmark.log"
exec 5>"tmp/benchmark-full.log"

echo "# $(date)   TASK=$TASK   RUNS=$RUNS   TIMEOUT=$TIMEOUT  $(uname -a)" | tee -a /dev/fd/4 | tee -a /dev/fd/5

echo "Running $RUNS times, showing avg time per run"

benchmark() {
    echo "--------------------------------" >&5
    echo "Running $RUNS times:" "$@" >&5
    if res="$(RUNS="$RUNS" TIMEOUT="$TIMEOUT" /usr/bin/time -o /dev/stdout -p bash -c '[ "${XTRACE:-0}" = "1" ] && set -o xtrace ; for i in $(seq 1 $RUNS); do timeout "$TIMEOUT" "$@" >&5 2>&5 || exit $?; done' '<string>' "$@" | awk "/^real/ {printf \"%7.3f\", \$2/$RUNS}")"; then
        echo "$res" '    <-' "$@" | tee -a /dev/fd/4 | tee -a /dev/fd/5
    elif [ "$?" = 124 ]; then
        echo "timeout" '    <-' "$@" | tee -a /dev/fd/4 | tee -a /dev/fd/5
    else
        echo "  error" '    <-' "$@" | tee -a /dev/fd/4 | tee -a /dev/fd/5
    fi

}

warmup() {
    timeout "$TIMEOUT" "$@" >&5 2>&5 || echo "warmup failed: $*" >&5
}

echo "test benchmark with local commands.."

benchmark uname
benchmark sleep 1

# benchmark err
# benchmark sleep 15
# exit 0

TEST_RUN_ARCH="$(uname -m | sed 's/arm64/arm/; s/aarch64/arm/')"
if [ "$TEST_RUN_ARCH" != "arm" ]; then
    TEST_RUN_ARCH="x86"
fi

echo "test benchmark with simple test run.."
benchmark ./spinrun --target "$TEST_RUN_ARCH" true | grep -E '^ *(error|timeout)' && {
    echo "benchmark test run failed"
    echo "try again:"
    set -x
    ./spinrun --target "$TEST_RUN_ARCH" true 2>&1
    exit 1
}

accels="hvf kvm tcg"

x86_cpus="host $(qemu-system-x86_64 -cpu help | awk '/^Recognized/{exit} NF && !/\(alias|^Available/ {print ($1=="x86" ? $2 : $1)}' | xargs)"
# x86_cpus="host max Skylake-Client Haswell-v4 qemu64 EPYC-Rome-v3"

arm_cpus="host $(qemu-system-aarch64 -cpu help | awk '/^Recognized/{exit} NF && !/\(alias|^Available/ {print $1}' | xargs)"
# arm_cpus="cortex-a53 max cortex-a72 neoverse-n1 cortex-a55 cortex-a57 host cortex-a76 cortex-a35"

if [ "$TASK" = "normal" ]; then
    echo
    echo "benchmark ./spinrun-x86, warmup.."

    warmup ./spinrun-x86 true
    warmup ./spinrun-x86 true
    echo "warmup done"
    echo "x86 with hardware acceleration:"
    if [ "$(uname)" = Darwin ]; then
        benchmark env SPINRUN_ACCEL=hvf ./spinrun-x86 -p true
    else
        if [ ! -r /dev/kvm ]; then
            echo "/dev/kvm unreadable, kvm will not work"
        fi
        benchmark env SPINRUN_ACCEL=kvm ./spinrun-x86 -p true
    fi
    echo "x86 without hardware acceleration:"
    benchmark env SPINRUN_ACCEL=tcg ./spinrun-x86 -p --qemu-args -cpu EPYC-Rome-v3,check=off -- true
    echo "x86 with default options:"
    benchmark ./spinrun-x86 true

    echo
    echo "benchmark ./spinrun-arm, warmup.."
    warmup ./spinrun-arm true
    warmup ./spinrun-arm true
    echo "warmup done"
    echo "arm with hardware acceleration:"
    if [ "$(uname)" = Darwin ]; then
        benchmark env SPINRUN_ACCEL=hvf ./spinrun-arm -p true
    else
        benchmark env SPINRUN_ACCEL=kvm ./spinrun-arm -p true
    fi
    echo "arm without hardware acceleration:"
    benchmark env SPINRUN_ACCEL=tcg ./spinrun-arm -p true
    echo "arm with default options:"
    benchmark ./spinrun-arm true

elif [ "$TASK" = "all_cpus" ]; then

    echo x86
    echo "x86_cpus: $x86_cpus"

    warmup ./spinrun-x86 true
    warmup ./spinrun-x86 true

    benchmark env ./spinrun-x86 true

    for accel in $accels; do
        for cpu in $x86_cpus; do
            case "$cpu" in
                486-v1 | Opteron_G4-v1 | Opteron_G5-v1 | athlon-v1 | coreduo-v1 | kvm32-v1 | n270-v1 | pentium-v1 | pentium2-v1 | pentium3-v1 | qemu32-v1 | base)
                    echo "skip cpu $cpu"
                    ;;
                *)
                    benchmark env SPINRUN_ACCEL="$accel" ./spinrun-x86 -p --qemu-args -cpu "$cpu" -- true
                    ;;
            esac
        done
    done

    echo

    echo arm
    echo "arm_cpus: $arm_cpus"

    warmup ./spinrun-arm true
    warmup ./spinrun-arm true

    benchmark env ./spinrun-arm true

    for accel in $accels; do
        for cpu in $arm_cpus; do
            case "$cpu" in
                cortex-a15 | cortex-a7)
                    echo "skip cpu $cpu"
                    ;;
                *)
                    for pmu in on off; do
                        benchmark env SPINRUN_ACCEL="$accel" ./spinrun-arm -p --qemu-args -cpu "$cpu,pmu=$pmu" -- true
                    done
                    ;;
            esac
        done
    done

else
    echo "usage:"
    echo "$0 normal|all_cpus <iterations> <iteration-timeout>"
    exit 1
fi

exit 0
