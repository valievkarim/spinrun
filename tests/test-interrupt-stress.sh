#!/bin/bash
# shellcheck disable=SC2016

set -o nounset -o errexit -o pipefail
set -o xtrace

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib.sh
. "$ROOT_DIR/tests/lib.sh"

SPINRUN_INTERRUPT_RUNS="${SPINRUN_INTERRUPT_RUNS:-1000}"
SPINRUN_INTERRUPT_CONTAINER_RUNS="${SPINRUN_INTERRUPT_CONTAINER_RUNS:-500}"
SPINRUN_INTERRUPT_SECONDS="${SPINRUN_INTERRUPT_SECONDS:-}"
SPINRUN_MEM="${SPINRUN_MEM:-1024}"
SPINRUN_BUILD_MEM="${SPINRUN_BUILD_MEM:-2048}"
SPINRUN_INTERRUPT_MODE="${SPINRUN_INTERRUPT_MODE:-direct}"

DEFAULT_CASES=(
    "qemu8|ubuntu:24.04|8"
    "qemu9|alpine:3.21|9"
    "qemu10|debian:13|10"
    "qemu11|debian:testing|11"
)

container_runtime() {
    if [[ -n "${CONTAINER_RUNTIME:-}" ]]; then
        read -r -a RUNTIME <<<"$CONTAINER_RUNTIME"
    elif command -v docker >/dev/null; then
        RUNTIME=(docker)
    elif command -v podman >/dev/null; then
        RUNTIME=(podman)
    else
        echo "docker or podman is required" >&2
        return 1
    fi
}

run_direct_interrupt_stress() {
    local target="$1"
    local runs="$2"
    local seconds="$3"
    local end=0
    local i

    make "$target" spinrun.tar.gz
    if [[ -n "$seconds" ]]; then
        end=$(($(date +%s) + seconds))
        i=1
        while [[ "$(date +%s)" -lt "$end" ]]; do
            echo "interrupt run $i"
            tests/tests-vm.sh "$target" test_interrupts
            i=$((i + 1))
        done
        return 0
    fi

    for i in $(seq 1 "$runs"); do
        echo "interrupt run $i"
        tests/tests-vm.sh "$target" test_interrupts
    done
}

run_container_interrupt_stress() {
    local qemu_case="$1"
    local runs="$2"
    local name
    local image
    local expected_major
    local case_safe
    local run_args

    IFS='|' read -r name image expected_major <<<"$qemu_case"
    case_safe="$(spinrun_log_safe_name "interrupt-$name-$image")"
    mkdir -p "$TEST_LOG_DIR/$case_safe"
    run_args=(run --rm)

    if [[ -n "${CONTAINER_PLATFORM:-}" ]]; then
        run_args+=(--platform "$CONTAINER_PLATFORM")
    fi

    if [[ -e /dev/kvm ]]; then
        run_args+=(--device /dev/kvm)
    fi

    spinrun_run_logged "interrupt-container-$case_safe" "$(quote_cmd "$0" "$qemu_case")" \
        "${RUNTIME[@]}" "${run_args[@]}" \
        -e EXPECTED_QEMU_MAJOR="$expected_major" \
        -e SPINRUN_BUILD_MEM="$SPINRUN_BUILD_MEM" \
        -e SPINRUN_MEM="$SPINRUN_MEM" \
        -e SPINRUN_INTERRUPT_RUNS="$runs" \
        -e SPINRUN_INTERRUPT_SECONDS="$SPINRUN_INTERRUPT_SECONDS" \
        -e TEST_LOG_DIR="/logs/$case_safe" \
        -v "$ROOT_DIR:/work" \
        -v "$TEST_LOG_DIR:/logs" \
        "$image" \
        sh -lc '
            set -o nounset
            set -o errexit
            set -o xtrace

            cd /work
            cat /etc/os-release
            tests/install-deps.sh test-deps

            qemu_version="$(qemu-system-aarch64 --version | sed -n 1p)"
            qemu-system-x86_64 --version | sed -n 1p || true
            qemu_major="${qemu_version#*version }"
            qemu_major="${qemu_major%%.*}"
            if [ "$qemu_major" != "$EXPECTED_QEMU_MAJOR" ]; then
                echo "expected QEMU major $EXPECTED_QEMU_MAJOR, got: $qemu_version" >&2
                exit 1
            fi

            make clean-all
            make arm spinrun.tar.gz
            if [ -n "${SPINRUN_INTERRUPT_SECONDS:-}" ]; then
                end=$(($(date +%s) + SPINRUN_INTERRUPT_SECONDS))
                i=1
                while [ "$(date +%s)" -lt "$end" ]; do
                    echo "interrupt run $i"
                    tests/tests-vm.sh arm test_interrupts
                    i=$((i + 1))
                done
                exit 0
            fi
            for i in $(seq 1 "$SPINRUN_INTERRUPT_RUNS"); do
                echo "interrupt run $i"
                tests/tests-vm.sh arm test_interrupts
            done
        '
}

main() {
    local qemu_case

    cd "$ROOT_DIR"

    case "$SPINRUN_INTERRUPT_MODE" in
        direct)
            spinrun_run_logged "interrupt-direct-arm" \
                "SPINRUN_INTERRUPT_SECONDS=$SPINRUN_INTERRUPT_SECONDS SPINRUN_INTERRUPT_RUNS=$SPINRUN_INTERRUPT_RUNS SPINRUN_MEM=$SPINRUN_MEM $0" \
                run_direct_interrupt_stress arm "$SPINRUN_INTERRUPT_RUNS" "$SPINRUN_INTERRUPT_SECONDS"
            ;;
        containers)
            container_runtime
            if [[ $# -gt 0 ]]; then
                CASES=("$@")
            else
                CASES=("${DEFAULT_CASES[@]}")
            fi
            for qemu_case in "${CASES[@]}"; do
                run_container_interrupt_stress "$qemu_case" "$SPINRUN_INTERRUPT_CONTAINER_RUNS"
            done
            ;;
        all)
            spinrun_run_logged "interrupt-direct-arm" \
                "SPINRUN_INTERRUPT_MODE=direct SPINRUN_INTERRUPT_SECONDS=$SPINRUN_INTERRUPT_SECONDS SPINRUN_INTERRUPT_RUNS=$SPINRUN_INTERRUPT_RUNS SPINRUN_MEM=$SPINRUN_MEM $0" \
                run_direct_interrupt_stress arm "$SPINRUN_INTERRUPT_RUNS" "$SPINRUN_INTERRUPT_SECONDS"
            container_runtime
            if [[ $# -gt 0 ]]; then
                CASES=("$@")
            else
                CASES=("${DEFAULT_CASES[@]}")
            fi
            for qemu_case in "${CASES[@]}"; do
                run_container_interrupt_stress "$qemu_case" "$SPINRUN_INTERRUPT_CONTAINER_RUNS"
            done
            ;;
        *)
            echo "usage: SPINRUN_INTERRUPT_MODE=direct|containers|all $0 [qemu-case ...]" >&2
            return 1
            ;;
    esac
}

main "$@"
